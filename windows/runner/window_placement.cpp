#include "window_placement.h"

#include <flutter_windows.h>

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace window_placement {
namespace {

constexpr const wchar_t kPlacementKey[] =
    L"Software\\ApexDrama\\WindowPlacement";
constexpr const wchar_t kValueLeft[] = L"Left";
constexpr const wchar_t kValueTop[] = L"Top";
constexpr const wchar_t kValueWidth[] = L"Width";
constexpr const wchar_t kValueHeight[] = L"Height";
constexpr const wchar_t kValueMaximized[] = L"Maximized";

// First launch sizing: fit comfortably inside the work area, larger screens
// get a larger window, capped so the 1200dp content column stays readable
// instead of floating in a sea of empty space.
constexpr double kAdaptiveWorkAreaFraction = 0.85;
constexpr double kAdaptiveMarginLogical = 16.0;
constexpr double kAdaptiveMaxLogicalWidth = 1920.0;
constexpr double kAdaptiveMaxLogicalHeight = 1200.0;

// Saved bounds are ignored if less than this logical patch remains visible
// (e.g. the monitor they were on was unplugged).
constexpr double kMinVisibleLogical = 80.0;

bool ReadDword(HKEY key, const wchar_t* name, DWORD* out) {
  DWORD type = 0;
  DWORD size = sizeof(DWORD);
  DWORD value = 0;
  const LSTATUS status =
      RegQueryValueExW(key, name, nullptr, &type,
                       reinterpret_cast<LPBYTE>(&value), &size);
  if (status != ERROR_SUCCESS || type != REG_DWORD ||
      size != sizeof(DWORD)) {
    return false;
  }
  *out = value;
  return true;
}

bool WriteDword(HKEY key, const wchar_t* name, DWORD value) {
  return RegSetValueExW(key, name, 0, REG_DWORD,
                        reinterpret_cast<const BYTE*>(&value),
                        sizeof(value)) == ERROR_SUCCESS;
}

bool LoadStoredBounds(RECT* bounds, bool* maximized) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kPlacementKey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD left = 0;
  DWORD top = 0;
  DWORD width = 0;
  DWORD height = 0;
  DWORD maximized_value = 0;
  const bool ok = ReadDword(key, kValueLeft, &left) &&
                  ReadDword(key, kValueTop, &top) &&
                  ReadDword(key, kValueWidth, &width) &&
                  ReadDword(key, kValueHeight, &height) &&
                  ReadDword(key, kValueMaximized, &maximized_value);
  RegCloseKey(key);
  if (!ok || width == 0 || height == 0 || width > 32768 || height > 32768) {
    return false;
  }
  const LONG x = static_cast<LONG>(static_cast<std::int32_t>(left));
  const LONG y = static_cast<LONG>(static_cast<std::int32_t>(top));
  *bounds = RECT{x, y, x + static_cast<LONG>(width),
                 y + static_cast<LONG>(height)};
  *maximized = maximized_value != 0;
  return true;
}

// Returns true and writes clamped physical screen bounds when |stored| still
// overlaps its nearest monitor enough to be useful.
bool NormalizeSavedBounds(const RECT& stored,
                          int min_logical_width,
                          int min_logical_height,
                          RECT* out) {
  const LONG stored_width = stored.right - stored.left;
  const LONG stored_height = stored.bottom - stored.top;
  if (stored_width <= 0 || stored_height <= 0) {
    return false;
  }

  HMONITOR monitor = MonitorFromRect(&stored, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!monitor || !GetMonitorInfoW(monitor, &info)) {
    return false;
  }

  const RECT& work = info.rcWork;
  const LONG work_width = work.right - work.left;
  const LONG work_height = work.bottom - work.top;
  if (work_width <= 0 || work_height <= 0) {
    return false;
  }

  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale =
      dpi == 0 ? 1.0 : std::max(0.5, static_cast<double>(dpi) / 96.0);
  const LONG min_visible =
      static_cast<LONG>(std::lround(kMinVisibleLogical * scale));
  RECT visible{};
  if (!IntersectRect(&visible, &stored, &work) ||
      visible.right - visible.left < min_visible ||
      visible.bottom - visible.top < min_visible) {
    return false;
  }

  const LONG min_width = std::min<LONG>(
      static_cast<LONG>(std::lround(min_logical_width * scale)), work_width);
  const LONG min_height = std::min<LONG>(
      static_cast<LONG>(std::lround(min_logical_height * scale)), work_height);
  const LONG width = std::clamp(stored_width, min_width, work_width);
  const LONG height = std::clamp(stored_height, min_height, work_height);
  const LONG left = std::clamp(stored.left, work.left, work.right - width);
  const LONG top = std::clamp(stored.top, work.top, work.bottom - height);
  *out = RECT{left, top, left + width, top + height};
  return true;
}

RECT AdaptiveBounds(HMONITOR monitor,
                    int default_logical_width,
                    int default_logical_height) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!monitor || !GetMonitorInfoW(monitor, &info)) {
    monitor = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
    info.cbSize = sizeof(info);
    if (!GetMonitorInfoW(monitor, &info)) {
      return RECT{0, 0, static_cast<LONG>(default_logical_width),
                  static_cast<LONG>(default_logical_height)};
    }
  }

  const RECT& work = info.rcWork;
  const LONG work_width = std::max<LONG>(1, work.right - work.left);
  const LONG work_height = std::max<LONG>(1, work.bottom - work.top);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale =
      dpi == 0 ? 1.0 : std::max(0.5, static_cast<double>(dpi) / 96.0);
  const double logical_work_width = static_cast<double>(work_width) / scale;
  const double logical_work_height = static_cast<double>(work_height) / scale;

  const double available_width =
      std::max(1.0, logical_work_width - 2.0 * kAdaptiveMarginLogical);
  const double available_height =
      std::max(1.0, logical_work_height - 2.0 * kAdaptiveMarginLogical);

  const double width_floor = std::min(
      static_cast<double>(default_logical_width), available_width);
  const double width_ceiling =
      std::min(kAdaptiveMaxLogicalWidth, available_width);
  const double target_width = std::clamp(
      logical_work_width * kAdaptiveWorkAreaFraction,
      std::min(width_floor, width_ceiling), width_ceiling);

  const double height_floor = std::min(
      static_cast<double>(default_logical_height), available_height);
  const double height_ceiling =
      std::min(kAdaptiveMaxLogicalHeight, available_height);
  const double target_height = std::clamp(
      logical_work_height * kAdaptiveWorkAreaFraction,
      std::min(height_floor, height_ceiling), height_ceiling);

  const LONG physical_width = std::max<LONG>(
      1, static_cast<LONG>(std::lround(target_width * scale)));
  const LONG physical_height = std::max<LONG>(
      1, static_cast<LONG>(std::lround(target_height * scale)));
  const LONG width = std::min(physical_width, work_width);
  const LONG height = std::min(physical_height, work_height);
  const LONG left = work.left + (work_width - width) / 2;
  const LONG top = work.top + (work_height - height) / 2;
  return RECT{left, top, left + width, top + height};
}

}  // namespace

InitialPlacement ResolveInitialPlacement(int default_logical_width,
                                         int default_logical_height,
                                         int min_logical_width,
                                         int min_logical_height) {
  InitialPlacement placement{};
  RECT stored{};
  bool maximized = false;
  if (LoadStoredBounds(&stored, &maximized) &&
      NormalizeSavedBounds(stored, min_logical_width, min_logical_height,
                           &placement.bounds)) {
    placement.maximized = maximized;
    return placement;
  }

  // First launch: follow the monitor under the cursor so the window opens
  // where the user just clicked the app; fall back to the primary monitor.
  POINT cursor{};
  HMONITOR monitor =
      GetCursorPos(&cursor)
          ? MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST)
          : MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  placement.bounds = AdaptiveBounds(monitor, default_logical_width,
                                    default_logical_height);
  placement.maximized = false;
  return placement;
}

void SavePlacement(const RECT& normal_bounds, bool maximized) {
  const LONG width = normal_bounds.right - normal_bounds.left;
  const LONG height = normal_bounds.bottom - normal_bounds.top;
  if (width <= 0 || height <= 0) {
    return;
  }

  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kPlacementKey, 0, nullptr,
                      REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                      nullptr) != ERROR_SUCCESS) {
    return;
  }
  WriteDword(key, kValueLeft,
             static_cast<DWORD>(
                 static_cast<std::int32_t>(normal_bounds.left)));
  WriteDword(key, kValueTop,
             static_cast<DWORD>(
                 static_cast<std::int32_t>(normal_bounds.top)));
  WriteDword(key, kValueWidth, static_cast<DWORD>(width));
  WriteDword(key, kValueHeight, static_cast<DWORD>(height));
  WriteDword(key, kValueMaximized, maximized ? 1u : 0u);
  RegCloseKey(key);
}

}  // namespace window_placement