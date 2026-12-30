#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

class MiniPlayerWindow;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Saves the main window's normal bounds + maximized state.
  void SaveWindowPlacement(HWND hwnd);

  HWND caption_pin_ = nullptr;
  std::unique_ptr<MiniPlayerWindow> mini_player_;
  // Boss key (issue #159): global hotkey channel, kept as a member so the
  // handler outlives OnCreate (unlike the stack-local mini channel whose
  // registration the messenger retains). Hotkey id 'BOSS' as an int.
  std::unique_ptr<flutter::MethodChannel<>> boss_channel_;
  bool boss_registered_ = false;
  static constexpr int kBossHotKeyId = 0xB055;

  // Main-window placement state (persisted via window_placement).
  RECT normal_bounds_{};
  bool has_normal_bounds_ = false;
  bool last_maximized_ = false;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
