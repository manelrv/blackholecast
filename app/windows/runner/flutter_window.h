#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

#include "win32_window.h"

// A window that hosts a Flutter view and has no title bar: the app's own
// header bar is the top of the window and draws the caption buttons. The
// `blackholecast/window` channel (lib/data/window/
// method_channel_desktop_window.dart) serves what the header bar and the
// player-only mode ask of the window.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Whether |x|, |y| (screen pixels) are in the thin strip along the top edge
  // that resizes the window, which the Flutter view covers.
  bool InTopResizeStrip(int x, int y);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The `blackholecast/window` method calls.
  void HandleWindowCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void StartDrag();
  void SetPlayerOnly(bool on);
  void SetFullScreen(bool on);
  void NotifyMaximized();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Full screen: the placement to go back to.
  bool full_screen_ = false;
  WINDOWPLACEMENT placement_before_full_screen_ = {sizeof(WINDOWPLACEMENT)};

  // Player-only mode: the placement to go back to, and whether the window was
  // maximized.
  bool player_only_ = false;
  bool maximized_before_player_only_ = false;
  WINDOWPLACEMENT placement_before_player_only_ = {sizeof(WINDOWPLACEMENT)};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
