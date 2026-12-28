#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <windows.h>
#include <shellapi.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

// Marks a WM_COPYDATA message as the command-line arguments of a second launch
// (see main.cpp): the data is each argument in UTF-8 followed by a NUL.
constexpr ULONG_PTR kForwardedArgumentsId = 0x42484341;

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

  // Hands command-line arguments (this process's own, or those of a second
  // launch) to Dart over `blackholecast/desktop_open`, or keeps them until
  // Dart asks (lib/data/desktop/desktop_open_channel.dart).
  void OpenArguments(const std::vector<std::string>& arguments);

  // The data of a WM_COPYDATA message from another process (main.cpp), which
  // is not trusted: it must be exactly one or more non-empty, valid UTF-8
  // arguments each followed by a NUL, at most 64 KiB in all. Returns true only
  // when every argument was accepted (the sender takes it as the
  // acknowledgment); a malformed message, or one that would overflow the queue
  // of arguments waiting for Dart, is refused whole and nothing is kept.
  bool AcceptForwardedArguments(const char* data, DWORD size);

  // Files dropped on the window (WM_DROPFILES): to Dart over
  // `blackholecast/file_drop`, as the macOS window does.
  void HandleDrop(HDROP drop);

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
  bool QueueOpen(const std::vector<std::string>& arguments);
  void HandleOpenCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleDropCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void DeliverDrop(const std::vector<std::string>& paths);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // `blackholecast/desktop_open`: arguments that arrived before Dart called
  // `takePending` wait here; afterwards they go out at once.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> open_channel_;
  std::vector<std::string> pending_open_;
  size_t pending_open_bytes_ = 0;
  bool open_ready_ = false;

  // `blackholecast/file_drop`: the same for drops (each a list of paths).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> drop_channel_;
  std::vector<flutter::EncodableValue> pending_drops_;
  bool drop_ready_ = false;
  bool drop_declined_ = false;
  int32_t next_drop_token_ = 1;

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
