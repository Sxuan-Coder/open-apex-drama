#ifndef RUNNER_WINDOW_PLACEMENT_H_
#define RUNNER_WINDOW_PLACEMENT_H_

#include <windows.h>

// Initial window placement and persistence for the main window.
//
// The app must not open as a fixed 1080x720 window anchored at (10, 10):
// on 4K / ultrawide monitors at 100% display scaling that is a small box in
// the top-left corner. On first launch (or when the saved placement is no
// longer on any connected monitor) the window is sized as a fraction of the
// monitor work area and centered. Later launches restore the user's last
// normal bounds and maximized state from the per-user registry.
namespace window_placement {

struct InitialPlacement {
  // Physical screen coordinates, ready for CreateWindowEx.
  RECT bounds;
  bool maximized;
};

// default_logical_width/height are the baseline logical size (1080x720);
// min_logical_width/height mirror Win32Window::SetMinimumSize (400x600).
InitialPlacement ResolveInitialPlacement(int default_logical_width,
                                         int default_logical_height,
                                         int min_logical_width,
                                         int min_logical_height);

// Saves the normal (unmaximized) window rect plus the maximized flag.
// No-op when the rect is empty.
void SavePlacement(const RECT& normal_bounds, bool maximized);

}  // namespace window_placement

#endif  // RUNNER_WINDOW_PLACEMENT_H_