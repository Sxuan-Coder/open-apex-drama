#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "window_placement.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  // 决断实验开关：Impeller (OpenGLESSDF) vs Skia（构建后手动切换注释）。
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // Desktop window: restore the last saved bounds when they are still on a
  // connected monitor; otherwise open centered at an adaptive fraction of the
  // monitor work area (never a tiny 1080x720 box on 4K / ultrawide screens).
  // Minimum 400x600（窄到断点以下自动回退底部导航）。
  window.SetMinimumSize(Win32Window::Size(400, 600));
  const window_placement::InitialPlacement placement =
      window_placement::ResolveInitialPlacement(1080, 720, 400, 600);
  window.SetStartMaximized(placement.maximized);
  if (!window.Create(L"ApexDrama", placement.bounds, WS_OVERLAPPEDWINDOW, 0)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
