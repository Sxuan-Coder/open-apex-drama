#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <windowsx.h>
#include <dwmapi.h>

#include <algorithm>
#include <cmath>
#include <functional>
#include <optional>
#include <utility>

#include "caption_pin.h"
#include "flutter/generated_plugin_registrant.h"
#include "window_placement.h"

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_COLOR_NONE
#define DWMWA_COLOR_NONE 0xFFFFFFFE
#endif

namespace {
// Start with a 480dp long edge and keep the short edge >= 180dp so the
// controls stay usable; on 1080p+ desktops 16:9 -> 480x270, 9:16 -> 270x480.
constexpr LONG kMiniLongEdge = 480;
constexpr LONG kMiniMinShortEdge = 180;
constexpr int kMiniMargin = 16;
constexpr DWORD kMiniStyle = WS_POPUP | WS_THICKFRAME;
constexpr DWORD kMiniExStyle = WS_EX_APPWINDOW | WS_EX_TOPMOST;

struct FrameInsets {
  LONG left;
  LONG right;
  LONG bottom;
};

// Query the OS native non-client border for kMiniStyle at |dpi| so outer <->
// client conversions match DefWindowProc(WM_NCCALCSIZE) at every DPI.
// WS_POPUP|WS_THICKFRAME lacks WS_BORDER and is 1px thinner than
// WS_OVERLAPPEDWINDOW (7px vs 8px at 96 DPI); exceeding the native frame by
// even 1px leaves an unpainted white strip inside DWM's visible bounds.
FrameInsets MiniFrameInsets(UINT dpi) {
  using AdjustWindowRectExForDpiFn =
      BOOL(WINAPI*)(LPRECT, DWORD, BOOL, DWORD, UINT);
  static const auto adjust_for_dpi =
      reinterpret_cast<AdjustWindowRectExForDpiFn>(GetProcAddress(
          GetModuleHandleW(L"user32.dll"), "AdjustWindowRectExForDpi"));
  RECT rect{};
  const bool ok =
      (adjust_for_dpi && dpi != 0)
          ? adjust_for_dpi(&rect, kMiniStyle, FALSE, kMiniExStyle, dpi) != FALSE
          : AdjustWindowRectEx(&rect, kMiniStyle, FALSE, kMiniExStyle) != FALSE;
  if (!ok) return {7, 7, 7};
  return {-rect.left, rect.right, rect.bottom};
}

// Physical window bounds <-> Flutter client bounds (video display area).
SIZE WindowSizeForClient(SIZE client, const FrameInsets& frame) {
  return {client.cx + frame.left + frame.right, client.cy + frame.bottom};
}

SIZE ClientSizeForWindow(SIZE window, const FrameInsets& frame) {
  return {std::max<LONG>(1, window.cx - frame.left - frame.right),
          std::max<LONG>(1, window.cy - frame.bottom)};
}

double EffectiveAspect(double aspect, bool portrait) {
  return aspect > 0.0 ? aspect : (portrait ? 9.0 / 16.0 : 16.0 / 9.0);
}

// Derive client (video) size from the long edge and video aspect.
SIZE AspectSize(double aspect, LONG long_edge) {
  const LONG other = static_cast<LONG>(std::lround(
      aspect >= 1.0 ? long_edge / aspect : long_edge * aspect));
  return aspect >= 1.0
             ? SIZE{long_edge, std::max<LONG>(1, other)}
             : SIZE{std::max<LONG>(1, other), long_edge};
}

SIZE MinSizeForAspect(double aspect, UINT dpi) {
  const LONG short_edge = MulDiv(kMiniMinShortEdge, dpi, 96);
  return AspectSize(aspect, static_cast<LONG>(std::lround(
      aspect >= 1.0 ? short_edge * aspect : short_edge / aspect)));
}

SIZE FitToBounds(SIZE size, LONG max_w, LONG max_h) {
  const double scale = std::min({1.0, static_cast<double>(max_w) / size.cx,
                                 static_cast<double>(max_h) / size.cy});
  if (scale >= 1.0) return size;
  return {std::max<LONG>(1, static_cast<LONG>(std::lround(size.cx * scale))),
          std::max<LONG>(1, static_cast<LONG>(std::lround(size.cy * scale)))};
}

// 播放页全屏（window_manager setFullScreen）会把无边框窗口铺满整个显示器，
// 这不是用户想要的普通窗口尺寸；此时不能覆盖保存的 normal bounds，否则退出
// 全屏/关闭应用后，下次启动会恢复成全屏大小。
bool CoversFullMonitor(HWND hwnd) {
  RECT rect{};
  if (!GetWindowRect(hwnd, &rect)) {
    return false;
  }
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!monitor || !GetMonitorInfoW(monitor, &info)) {
    return false;
  }
  return rect.left <= info.rcMonitor.left && rect.top <= info.rcMonitor.top &&
         rect.right >= info.rcMonitor.right &&
         rect.bottom >= info.rcMonitor.bottom;
}
}  // namespace

// Host the existing Flutter view in a second HWND. Windows retains both the
// main window's snap layout and the normal bounds it will use when unsnapped.
class MiniPlayerWindow : public Win32Window {
 public:
  MiniPlayerWindow(Win32Window& main_window, flutter::FlutterEngine& engine,
                   std::function<void()> on_pointer_exited)
      : main_window_(main_window),
        engine_(engine),
        on_pointer_exited_(std::move(on_pointer_exited)) {}

  bool Enter(bool portrait) {
    if (GetHandle()) return true;
    in_size_move_ = false;
    pending_flutter_drag_ = false;
    flutter_drag_in_size_move_ = false;
    pending_orientation_.reset();
    if (aspect_ratio_ > 0.0) portrait = aspect_ratio_ < 1.0;
    if (!Place(portrait)) return false;
    if (!main_window_.TransferChildContent(*this)) {
      Destroy();
      return false;
    }
    ShowWindow(GetHandle(), SW_SHOW);
    ShowWindow(main_window_.GetHandle(), SW_HIDE);
    return true;
  }

  bool Exit() {
    if (!GetHandle()) return true;
    pending_flutter_drag_ = false;
    flutter_drag_in_size_move_ = false;
    const bool active = GetForegroundWindow() == GetHandle();
    if (!TransferChildContent(main_window_)) return false;
    ShowWindow(main_window_.GetHandle(), active ? SW_SHOW : SW_SHOWNA);
    Destroy();
    return true;
  }

  bool BeginFlutterDrag() {
    const HWND hwnd = GetHandle();
    if (!hwnd) return false;
    pending_flutter_drag_ = true;
    ReleaseCapture();
    if (!PostMessage(hwnd, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0)) {
      pending_flutter_drag_ = false;
      return false;
    }
    return true;
  }

  /// Sync pointer hover tracking after entering mini mode or ending a native
  /// move/resize: re-arm TME_LEAVE when the cursor is inside the video client
  /// area, or notify Dart immediately when the cursor is already outside.
  void SyncPointerHoverState() {
    const HWND child = GetChildContent();
    if (!child || !GetHandle()) return;
    if (IsCursorInsideClient()) {
      TRACKMOUSEEVENT tme{};
      tme.cbSize = sizeof(tme);
      tme.dwFlags = TME_LEAVE;
      tme.hwndTrack = child;
      TrackMouseEvent(&tme);
    } else if (on_pointer_exited_) {
      on_pointer_exited_();
    }
  }

  bool SetOrientation(bool portrait) {
    if (!GetHandle()) return true;
    if (aspect_ratio_ > 0.0) portrait = aspect_ratio_ < 1.0;
    return ApplyOrientation(portrait);
  }

  /// Update the video aspect ratio and immediately clamp the window size.
  bool SetAspectRatio(double aspect) {
    if (!(aspect > 0.0) || !std::isfinite(aspect)) return false;
    aspect_ratio_ = aspect;
    return !GetHandle() || ApplyOrientation(aspect < 1.0, true);
  }

 protected:
  bool OnCreate() override {
    ApplyFrameStyle();
    SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                     SWP_FRAMECHANGED);
    return true;
  }

  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override {
    // Let DefWindowProc compute the DPI- and style-accurate native resize
    // bands on left/right/bottom, and restore the top edge to drop the top
    // non-client border without over-insetting into the visible frame.
    if (message == WM_NCCALCSIZE) {
      auto* rect = wparam == TRUE
                       ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                       : reinterpret_cast<RECT*>(lparam);
      const LONG top = rect->top;
      const LRESULT result = DefWindowProc(hwnd, message, wparam, lparam);
      rect->top = top;
      return result;
    }
    if (message == WM_NCACTIVATE) {
      return 1;
    }
    // Keep a native drag strip on the top band (d07a89b): while paused or when
    // controls stay visible, the center/bottom is covered by playback buttons,
    // so the Flutter gesture channel alone is unreliable. Only apply it to
    // HTCLIENT hits so the native NC resize bands and corners win; reserve the
    // top corners for resizing and the top-right restore button.
    if (message == WM_NCHITTEST) {
      const LRESULT hit =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      if (hit == HTCLIENT) {
        POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
        RECT window{};
        if (GetWindowRect(hwnd, &window)) {
          const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
          const FrameInsets frame = MiniFrameInsets(dpi);
          const LONG strip = MulDiv(24, dpi, 96);
          const LONG buttons = MulDiv(52, dpi, 96);
          const LONG x = pt.x - window.left;
          const LONG y = pt.y - window.top;
          if (y >= 0 && y < strip && x >= frame.left &&
              x < (window.right - window.left) -
                      std::max(frame.right, buttons)) {
            return HTCAPTION;
          }
        }
      }
      return hit;
    }
    if (message == WM_SIZING) {
      ClampSizingRect(static_cast<UINT>(wparam),
                      reinterpret_cast<RECT*>(lparam));
      return TRUE;
    }
    if (message == WM_CLOSE) {
      PostMessage(main_window_.GetHandle(), WM_CLOSE, wparam, lparam);
      return 0;
    }
    if (message == WM_ENTERSIZEMOVE) {
      in_size_move_ = true;
      flutter_drag_in_size_move_ = pending_flutter_drag_;
      pending_flutter_drag_ = false;
    }
    if (message == WM_EXITSIZEMOVE) {
      if (aspect_ratio_ > 0.0) portrait_ = aspect_ratio_ < 1.0;
      RECT rect{};
      if (GetWindowRect(hwnd, &rect)) {
        const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
        const SIZE client = ClientSizeForWindow(
            {rect.right - rect.left, rect.bottom - rect.top},
            MiniFrameInsets(dpi));
        sizes_[portrait_] = {MulDiv(client.cx, 96, dpi),
                             MulDiv(client.cy, 96, dpi)};
      }
      in_size_move_ = false;
      const bool finish_flutter_drag = flutter_drag_in_size_move_;
      flutter_drag_in_size_move_ = false;
      if (finish_flutter_drag) {
        CompleteFlutterDragPointer();
      }
      SyncPointerHoverState();
    }
    if (pending_orientation_ && (message == WM_EXITSIZEMOVE ||
        (message == WM_SIZE && wparam == SIZE_RESTORED))) {
      SetOrientation(*pending_orientation_);
    }
    engine_.ProcessExternalWindowMessage(hwnd, message, wparam, lparam);
    const LRESULT result =
        Win32Window::MessageHandler(hwnd, message, wparam, lparam);
    if (message == WM_SYSCOMMAND) {
      pending_flutter_drag_ = false;
    } else if (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) {
      SyncPointerHoverState();
    } else if (message == WM_DWMCOLORIZATIONCOLORCHANGED ||
               message == WM_SETTINGCHANGE) {
      ApplyFrameStyle();
    }
    return result;
  }

 private:
  void ApplyFrameStyle() {
    const HWND hwnd = GetHandle();
    if (!hwnd) return;
    // Win11 removes the border; Win10 uses dark mode DWM border line.
    const BOOL dark = TRUE;
    DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                          sizeof(dark));
    const DWORD corner = DWMWCP_DONOTROUND;
    DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner,
                          sizeof(corner));
    const COLORREF border = DWMWA_COLOR_NONE;
    DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &border, sizeof(border));
  }

  bool Place(bool portrait) {
    HWND hwnd = GetHandle();
    HMONITOR monitor = MonitorFromWindow(hwnd ? hwnd : main_window_.GetHandle(),
                                         MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    RECT current{};
    if (!GetMonitorInfo(monitor, &info) ||
        (hwnd && !GetWindowRect(hwnd, &current))) {
      return false;
    }
    const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    const FrameInsets frame = MiniFrameInsets(dpi);
    const LONG margin = MulDiv(kMiniMargin, dpi, 96);
    const RECT& work = info.rcWork;
    const double aspect = EffectiveAspect(aspect_ratio_, portrait);
    // Keep the user's long edge and derive the client (video) size from the
    // aspect, then fit it into the monitor work area.
    const SIZE base = sizes_[portrait ? 1 : 0];
    const LONG long_edge = MulDiv(portrait ? base.cy : base.cx, dpi, 96);
    const SIZE max_client = ClientSizeForWindow(
        {std::max<LONG>(1, work.right - work.left - 2 * margin),
         std::max<LONG>(1, work.bottom - work.top - 2 * margin)},
        frame);
    const SIZE client =
        FitToBounds(AspectSize(aspect, long_edge), max_client.cx, max_client.cy);
    const SIZE window = WindowSizeForClient(client, frame);
    const LONG width = window.cx;
    const LONG height = window.cy;
    const LONG x = hwnd ? std::clamp(current.left, work.left, work.right - width)
                        : work.right - width - margin;
    const LONG y = hwnd ? std::clamp(current.top, work.top, work.bottom - height)
                        : work.bottom - height - margin;
    if (hwnd) {
      if (!SetWindowPos(hwnd, nullptr, x, y, width, height,
                        SWP_NOZORDER | SWP_NOACTIVATE)) {
        return false;
      }
    } else if (!Create(L"ApexDrama", {x, y, x + width, y + height}, kMiniStyle,
                       kMiniExStyle)) {
      return false;
    }
    portrait_ = portrait;
    return true;
  }

  bool ApplyOrientation(bool portrait, bool force = false) {
    if (in_size_move_ || IsIconic(GetHandle())) {
      pending_orientation_ = portrait;
      return true;
    }
    pending_orientation_.reset();
    return (!force && portrait == portrait_) || Place(portrait);
  }

  /// WM_SIZING: clamp the dragged rect to the video aspect, anchoring the
  /// non-dragged edges and staying within the monitor work area.
  void ClampSizingRect(UINT edge, RECT* rect) {
    const HWND hwnd = GetHandle();
    const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
    const FrameInsets frame = MiniFrameInsets(dpi);
    const double aspect = EffectiveAspect(aspect_ratio_, portrait_);
    const SIZE min = MinSizeForAspect(aspect, dpi);
    const SIZE min_window = WindowSizeForClient(min, frame);

    MONITORINFO info{};
    info.cbSize = sizeof(info);
    const bool has_work =
        GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                       &info) != FALSE;
    SIZE max_client = {LONG_MAX, LONG_MAX};
    if (has_work) {
      const LONG margin = MulDiv(kMiniMargin, dpi, 96);
      const SIZE max_window = {
          std::max<LONG>(min_window.cx,
                         info.rcWork.right - info.rcWork.left - 2 * margin),
          std::max<LONG>(min_window.cy,
                         info.rcWork.bottom - info.rcWork.top - 2 * margin)};
      max_client = ClientSizeForWindow(max_window, frame);
    }

    const SIZE dragged = ClientSizeForWindow(
        {rect->right - rect->left, rect->bottom - rect->top}, frame);
    LONG width;
    LONG height;
    if (edge == WMSZ_TOP || edge == WMSZ_BOTTOM) {
      height = std::clamp(dragged.cy, min.cy, max_client.cy);
      width = std::clamp(static_cast<LONG>(std::lround(height * aspect)),
                         min.cx, max_client.cx);
      height = std::max<LONG>(
          min.cy, static_cast<LONG>(std::lround(width / aspect)));
    } else {
      width = std::clamp(dragged.cx, min.cx, max_client.cx);
      height = std::clamp(static_cast<LONG>(std::lround(width / aspect)),
                          min.cy, max_client.cy);
      width = std::max<LONG>(
          min.cx, static_cast<LONG>(std::lround(height * aspect)));
    }

    const SIZE outer = WindowSizeForClient({width, height}, frame);
    if (edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT)
      rect->left = rect->right - outer.cx;
    else
      rect->right = rect->left + outer.cx;
    if (edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT)
      rect->top = rect->bottom - outer.cy;
    else
      rect->bottom = rect->top + outer.cy;

    if (has_work) {
      const RECT& work = info.rcWork;
      const LONG dx =
          rect->right > work.right
              ? work.right - rect->right
              : (rect->left < work.left ? work.left - rect->left : 0);
      const LONG dy =
          rect->bottom > work.bottom
              ? work.bottom - rect->bottom
              : (rect->top < work.top ? work.top - rect->top : 0);
      OffsetRect(rect, dx, dy);
    }
  }

  bool IsCursorInsideClient() {
    const HWND hwnd = GetHandle();
    if (!hwnd || !IsWindowVisible(hwnd)) return false;
    POINT pt{};
    if (!GetCursorPos(&pt)) return false;
    RECT client{};
    if (!GetClientRect(hwnd, &client)) return false;
    POINT client_pt = pt;
    if (!ScreenToClient(hwnd, &client_pt)) return false;
    if (!PtInRect(&client, client_pt)) return false;
    const HWND under = WindowFromPoint(pt);
    return under == hwnd || IsChild(hwnd, under);
  }

  /// ReleaseCapture + SC_MOVE consumes WM_LBUTTONUP inside DefWindowProc's
  /// modal move loop, leaving Flutter's embedder thinking the mouse button is
  /// still pressed. Synthesize WM_LBUTTONUP on the child Flutter view once the
  /// drag loop finishes so hover/leave tracking recovers cleanly.
  void CompleteFlutterDragPointer() {
    const HWND child = GetChildContent();
    if (!child) return;
    POINT pt{};
    if (!GetCursorPos(&pt) || !ScreenToClient(child, &pt)) {
      pt = {0, 0};
    }
    SendMessage(child, WM_LBUTTONUP, 0, MAKELPARAM(pt.x, pt.y));
  }

  Win32Window& main_window_;
  flutter::FlutterEngine& engine_;
  std::function<void()> on_pointer_exited_;
  bool portrait_ = false;
  bool in_size_move_ = false;
  bool pending_flutter_drag_ = false;
  bool flutter_drag_in_size_move_ = false;
  double aspect_ratio_ = 0.0;
  std::optional<bool> pending_orientation_;
  SIZE sizes_[2] = {AspectSize(16.0 / 9.0, kMiniLongEdge),
                    AspectSize(9.0 / 16.0, kMiniLongEdge)};
};

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Remember the initial normal bounds so closing while maximized can still
  // save a sensible restore rectangle.
  if (GetWindowRect(GetHandle(), &normal_bounds_)) {
    has_normal_bounds_ = true;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  mini_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "apexduanju/mini_player",
      &flutter::StandardMethodCodec::GetInstance());
  mini_player_ = std::make_unique<MiniPlayerWindow>(
      *this, *flutter_controller_->engine(), [this]() {
        if (mini_channel_) {
          mini_channel_->InvokeMethod("pointerExited", nullptr);
        }
      });
  mini_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    bool ok;
    const bool is_enter = call.method_name() == "enter";
    if ((is_enter || call.method_name() == "setOrientation") &&
        call.arguments() &&
        std::holds_alternative<bool>(*call.arguments())) {
      const bool portrait = std::get<bool>(*call.arguments());
      ok = is_enter ? mini_player_->Enter(portrait)
                    : mini_player_->SetOrientation(portrait);
    } else if (call.method_name() == "setAspectRatio" && call.arguments() &&
               std::holds_alternative<double>(*call.arguments())) {
      ok = mini_player_->SetAspectRatio(std::get<double>(*call.arguments()));
    } else if (call.method_name() == "exit") {
      ok = mini_player_->Exit();
    } else if (call.method_name() == "drag" && mini_player_->GetHandle()) {
      ok = mini_player_->BeginFlutterDrag();
    } else {
      result->NotImplemented();
      return;
    }
    if (ok) {
      result->Success();
      if (is_enter) {
        mini_player_->SyncPointerHoverState();
      }
    } else {
      result->Error("window", "Could not change mini player mode");
    }
  });
  // Boss key (issue #159): Ctrl+Alt+B as a system-wide hotkey so it works
  // while the window is hidden and while another app has focus. hide/show
  // target whichever window is visible: in mini mode the Flutter view lives
  // in the mini HWND and the main window is already hidden, so hiding the
  // main window would leave the mini window on screen.
  boss_channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "apexduanju/boss_key",
      &flutter::StandardMethodCodec::GetInstance());
  boss_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "register") {
      // Dart sends {keyId, control, alt, shift, meta} (the user-configurable
      // combo, see boss_key_prefs.dart); map it to a Win32 VK + modifiers.
      // Argument-less calls fall back to the default Ctrl+Alt+B.
      int64_t key_id = 0x62;  // LogicalKeyboardKey.keyB
      UINT modifiers = MOD_CONTROL | MOD_ALT;
      if (call.arguments() &&
          std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
        const auto& args =
            std::get<flutter::EncodableMap>(*call.arguments());
        // NB: EncodableValue(std::string(...)) must be spelled out -- from a
        // bare const char* the variant picks bool instead of string, the
        // find() below then never matches and registration silently fails.
        auto get_int = [&args](const char* name) -> int64_t {
          auto it = args.find(flutter::EncodableValue(std::string(name)));
          if (it == args.end()) return 0;
          // StandardMessageCodec sends small ints as int32 -- accept both.
          if (std::holds_alternative<int64_t>(it->second)) {
            return std::get<int64_t>(it->second);
          }
          if (std::holds_alternative<int32_t>(it->second)) {
            return std::get<int32_t>(it->second);
          }
          if (std::holds_alternative<double>(it->second)) {
            return static_cast<int64_t>(std::get<double>(it->second));
          }
          return 0;
        };
        auto get_bool = [&args](const char* name) -> bool {
          auto it = args.find(flutter::EncodableValue(std::string(name)));
          return it != args.end() &&
                 std::holds_alternative<bool>(it->second) &&
                 std::get<bool>(it->second);
        };
        key_id = get_int("keyId");
        modifiers = 0;
        if (get_bool("control")) modifiers |= MOD_CONTROL;
        if (get_bool("alt")) modifiers |= MOD_ALT;
        if (get_bool("shift")) modifiers |= MOD_SHIFT;
        if (get_bool("meta")) modifiers |= MOD_WIN;
      }
      UINT vk = 0;
      if (key_id >= 0x61 && key_id <= 0x7A) {
        vk = static_cast<UINT>(key_id - 0x20);  // a-z -> 'A'-'Z'
      } else if (key_id >= 0x30 && key_id <= 0x39) {
        vk = static_cast<UINT>(key_id);  // 0-9
      } else if (key_id >= 0x100000801 && key_id <= 0x10000080C) {
        vk = 0x70 + static_cast<UINT>(key_id - 0x100000801);  // F1-F12
      }
      if (boss_registered_) {
        UnregisterHotKey(GetHandle(), kBossHotKeyId);
        boss_registered_ = false;
      }
      boss_registered_ =
          vk != 0 && RegisterHotKey(GetHandle(), kBossHotKeyId,
                                    modifiers | MOD_NOREPEAT, vk) != FALSE;
      result->Success(flutter::EncodableValue(boss_registered_));
    } else if (call.method_name() == "unregister") {
      if (boss_registered_) {
        UnregisterHotKey(GetHandle(), kBossHotKeyId);
        boss_registered_ = false;
      }
      result->Success();
    } else if (call.method_name() == "hide" || call.method_name() == "show") {
      HWND target = mini_player_ ? mini_player_->GetHandle() : nullptr;
      if (!target) target = GetHandle();
      if (call.method_name() == "hide") {
        ShowWindow(target, SW_HIDE);
      } else {
        ShowWindow(target, SW_SHOW);
        SetForegroundWindow(target);
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  if (!SetChildContent(flutter_controller_->view()->GetNativeWindow())) return false;
  caption_pin_ = CreateCaptionPin(GetHandle());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (boss_registered_) {
    UnregisterHotKey(GetHandle(), kBossHotKeyId);
    boss_registered_ = false;
  }
  boss_channel_.reset();
  mini_channel_.reset();
  caption_pin_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  mini_player_.reset();

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Boss key global hotkey (issue #159): checked before the engine so the
  // toggle reaches Dart even while the window is hidden / unfocused.
  if (message == WM_HOTKEY && wparam == kBossHotKeyId && boss_channel_) {
    boss_channel_->InvokeMethod("bossKeyPressed", nullptr);
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_SIZE:
      if (wparam == SIZE_MAXIMIZED) {
        last_maximized_ = true;
      } else if (wparam == SIZE_RESTORED && IsWindowVisible(hwnd) &&
                 !IsIconic(hwnd) && !CoversFullMonitor(hwnd)) {
        last_maximized_ = false;
        RECT rect{};
        if (GetWindowRect(hwnd, &rect)) {
          normal_bounds_ = rect;
          has_normal_bounds_ = true;
        }
      }
      break;
    case WM_MOVE:
      if (IsWindowVisible(hwnd) && !IsZoomed(hwnd) && !IsIconic(hwnd) &&
          !CoversFullMonitor(hwnd)) {
        RECT rect{};
        if (GetWindowRect(hwnd, &rect)) {
          normal_bounds_ = rect;
          has_normal_bounds_ = true;
        }
      }
      break;
    case WM_EXITSIZEMOVE:
    case WM_CLOSE:
      SaveWindowPlacement(hwnd);
      break;
    case WM_ENDSESSION:
      if (wparam != 0) {
        SaveWindowPlacement(hwnd);
      }
      break;
    case WM_THEMECHANGED:
    case WM_SETTINGCHANGE:
    case WM_DWMCOLORIZATIONCOLORCHANGED:
      if (caption_pin_) InvalidateRect(caption_pin_, nullptr, FALSE);
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  const LRESULT result = Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  if (message == WM_WINDOWPOSCHANGED && caption_pin_) {
    UpdateCaptionPin(caption_pin_);
  }
  return result;
}

void FlutterWindow::SaveWindowPlacement(HWND hwnd) {
  if (IsWindowVisible(hwnd) && !IsIconic(hwnd) && !IsZoomed(hwnd) &&
      !CoversFullMonitor(hwnd)) {
    RECT rect{};
    if (GetWindowRect(hwnd, &rect)) {
      normal_bounds_ = rect;
      has_normal_bounds_ = true;
    }
  }
  if (has_normal_bounds_) {
    window_placement::SavePlacement(normal_bounds_, last_maximized_);
  }
}
