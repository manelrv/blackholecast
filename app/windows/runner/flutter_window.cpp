#include "flutter_window.h"

#include <commctrl.h>
#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <algorithm>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Smallest window, like the other desktop apps: 360x480 of content.
constexpr int kMinWidth = 360;
constexpr int kMinHeight = 480;

// Player-only minimum (S8): the header row, title, seek bar and transport
// (lib/ui/shell/player_only_view.dart, minWindowWidth / minWindowHeight).
constexpr int kPlayerOnlyMinWidth = 320;
constexpr int kPlayerOnlyMinHeight = 220;
// The mini window of the player-only mode, like the Mac: 360x600.
constexpr int kPlayerOnlyWidth = 360;
constexpr int kPlayerOnlyHeight = 600;

// Height in dp of the strip along the top edge that resizes the window. It is
// thin because the caption buttons touch the edge.
constexpr int kTopResizeStrip = 4;

// Bound for what another process hands the window: a forwarded command line.
constexpr DWORD kMaxForwardedBytes = 64 * 1024;

double ScaleOf(HWND hwnd) { return GetDpiForWindow(hwnd) / 96.0; }

// Thickness of the resize frame of a window, in pixels.
int FrameThickness(HWND hwnd) {
  const UINT dpi = GetDpiForWindow(hwnd);
  return GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

// The Flutter view covers the whole client area, so the top resize strip would
// never reach the window: the view says the point is not its own, and the
// system asks the top-level window instead.
LRESULT CALLBACK ViewSubclassProc(HWND hwnd, UINT message, WPARAM wparam,
                                  LPARAM lparam, UINT_PTR, DWORD_PTR data) {
  if (message == WM_NCHITTEST) {
    auto* window = reinterpret_cast<FlutterWindow*>(data);
    if (window->InTopResizeStrip(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam))) {
      return HTTRANSPARENT;
    }
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(),
                    ViewSubclassProc, 1,
                    reinterpret_cast<DWORD_PTR>(this));

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "blackholecast/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleWindowCall(call, std::move(result));
      });

  open_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "blackholecast/desktop_open",
          &flutter::StandardMethodCodec::GetInstance());
  open_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleOpenCall(call, std::move(result));
      });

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
  window_channel_ = nullptr;
  open_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    // The command line of a second launch, forwarded by main.cpp.
    case WM_COPYDATA: {
      const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data == nullptr || data->dwData != kForwardedArgumentsId ||
          data->lpData == nullptr || data->cbData > kMaxForwardedBytes) {
        break;
      }
      const char* text = static_cast<const char*>(data->lpData);
      std::vector<std::string> arguments;
      size_t start = 0;
      for (size_t i = 0; i < data->cbData; ++i) {
        if (text[i] == '\0') {
          arguments.emplace_back(text + start, i - start);
          start = i + 1;
        }
      }
      OpenArguments(arguments);
      return TRUE;
    }

    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;

    // No title bar: the client area starts at the top of the window. The
    // sides and the bottom keep the system frame (resize edges, shadow,
    // snapping); a maximized window overhangs the monitor by that frame, so
    // its top moves down by the same amount.
    case WM_NCCALCSIZE: {
      if (full_screen_ && wparam == TRUE) {
        return 0;
      }
      // With |wparam| set |lparam| holds the new window rectangle in the
      // first of three, otherwise it is the rectangle itself: the client
      // rectangle replaces it either way.
      RECT* client = wparam == TRUE
                         ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)
                                ->rgrc[0]
                         : reinterpret_cast<RECT*>(lparam);
      const LONG top = client->top;
      const LRESULT result = DefWindowProc(hwnd, message, wparam, lparam);
      client->top = IsZoomed(hwnd) ? top + FrameThickness(hwnd) : top;
      return result;
    }

    case WM_NCHITTEST: {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      if (InTopResizeStrip(x, y)) {
        RECT window_rect;
        GetWindowRect(hwnd, &window_rect);
        const int corner = FrameThickness(hwnd) * 2;
        if (x < window_rect.left + corner) {
          return HTTOPLEFT;
        }
        if (x >= window_rect.right - corner) {
          return HTTOPRIGHT;
        }
        return HTTOP;
      }
      break;
    }

    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      RECT window_rect;
      RECT client_rect;
      GetWindowRect(hwnd, &window_rect);
      GetClientRect(hwnd, &client_rect);
      const double scale = ScaleOf(hwnd);
      const int min_width = player_only_ ? kPlayerOnlyMinWidth : kMinWidth;
      const int min_height = player_only_ ? kPlayerOnlyMinHeight : kMinHeight;
      info->ptMinTrackSize.x = static_cast<LONG>(min_width * scale) +
                               (window_rect.right - window_rect.left) -
                               client_rect.right;
      info->ptMinTrackSize.y = static_cast<LONG>(min_height * scale) +
                               (window_rect.bottom - window_rect.top) -
                               client_rect.bottom;
      return 0;
    }

    case WM_SIZE:
      // The header bar shows Maximize or Restore. The base class sizes the
      // view.
      if (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED) {
        NotifyMaximized();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

bool FlutterWindow::InTopResizeStrip(int x, int y) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || full_screen_ || IsZoomed(hwnd)) {
    return false;
  }
  RECT window_rect;
  GetWindowRect(hwnd, &window_rect);
  const int strip = static_cast<int>(kTopResizeStrip * ScaleOf(hwnd));
  return x >= window_rect.left && x < window_rect.right &&
         y >= window_rect.top && y < window_rect.top + strip;
}

void FlutterWindow::NotifyMaximized() {
  if (!window_channel_) {
    return;
  }
  window_channel_->InvokeMethod(
      "maximized", std::make_unique<flutter::EncodableValue>(
                       IsZoomed(GetHandle()) != FALSE));
}

// Moves the window with the mouse until the button is released (the header
// bar's empty area): the system's own caption drag, so the window snaps to
// the screen edges and a maximized one comes back under the pointer.
void FlutterWindow::StartDrag() {
  HWND hwnd = GetHandle();
  POINT cursor;
  GetCursorPos(&cursor);
  ReleaseCapture();
  SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION,
              MAKELPARAM(cursor.x, cursor.y));
}

void FlutterWindow::SetFullScreen(bool on) {
  HWND hwnd = GetHandle();
  if (on == full_screen_) {
    return;
  }
  if (on) {
    GetWindowPlacement(hwnd, &placement_before_full_screen_);
    MONITORINFO monitor = {sizeof(MONITORINFO)};
    GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                   &monitor);
    full_screen_ = true;
    SetWindowPos(hwnd, HWND_TOP, monitor.rcMonitor.left, monitor.rcMonitor.top,
                 monitor.rcMonitor.right - monitor.rcMonitor.left,
                 monitor.rcMonitor.bottom - monitor.rcMonitor.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    full_screen_ = false;
    SetWindowPlacement(hwnd, &placement_before_full_screen_);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  }
}

// Shrinks the window to the player-only size (360x600 of content) keeping its
// top-left corner, or puts it back as it was.
void FlutterWindow::SetPlayerOnly(bool on) {
  HWND hwnd = GetHandle();
  if (on == player_only_) {
    return;
  }
  player_only_ = on;
  if (on) {
    SetFullScreen(false);
    maximized_before_player_only_ = IsZoomed(hwnd) != FALSE;
    GetWindowPlacement(hwnd, &placement_before_player_only_);
    if (maximized_before_player_only_) {
      ShowWindow(hwnd, SW_RESTORE);
    }
    RECT window_rect;
    RECT client_rect;
    GetWindowRect(hwnd, &window_rect);
    GetClientRect(hwnd, &client_rect);
    const double scale = ScaleOf(hwnd);
    const int width = static_cast<int>(kPlayerOnlyWidth * scale) +
                      (window_rect.right - window_rect.left) - client_rect.right;
    const int height = static_cast<int>(kPlayerOnlyHeight * scale) +
                       (window_rect.bottom - window_rect.top) -
                       client_rect.bottom;
    SetWindowPos(hwnd, nullptr, window_rect.left, window_rect.top, width,
                 height, SWP_NOZORDER | SWP_NOACTIVATE);
  } else {
    // The normal (not maximized) frame it had, then maximized again if it was.
    WINDOWPLACEMENT restore = placement_before_player_only_;
    restore.showCmd = SW_SHOWNORMAL;
    SetWindowPlacement(hwnd, &restore);
    if (maximized_before_player_only_) {
      ShowWindow(hwnd, SW_MAXIMIZE);
    }
  }
}

void FlutterWindow::HandleWindowCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  HWND hwnd = GetHandle();
  const std::string& method = call.method_name();
  const bool* flag = call.arguments() == nullptr
                         ? nullptr
                         : std::get_if<bool>(call.arguments());
  const bool takes_flag = method == "setPlayerOnly" ||
                          method == "setAlwaysOnTop";
  if (hwnd == nullptr) {
    result->Error("no-window", "The window is gone");
    return;
  }
  if (takes_flag && flag == nullptr) {
    result->Error("bad-args", "bool expected");
    return;
  }

  if (method == "setPlayerOnly") {
    SetPlayerOnly(*flag);
  } else if (method == "setAlwaysOnTop") {
    SetWindowPos(hwnd, *flag ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  } else if (method == "keepOnTopSupported") {
    result->Success(flutter::EncodableValue(true));
    return;
  } else if (method == "startDrag") {
    // The answer first: the drag runs until the button is released.
    result->Success();
    StartDrag();
    return;
  } else if (method == "zoom" || method == "toggleMaximize") {
    ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
  } else if (method == "minimize") {
    ShowWindow(hwnd, SW_MINIMIZE);
  } else if (method == "toggleFullScreen") {
    SetFullScreen(!full_screen_);
  } else if (method == "close") {
    PostMessage(hwnd, WM_CLOSE, 0, 0);
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

void FlutterWindow::OpenArguments(const std::vector<std::string>& arguments) {
  for (const std::string& argument : arguments) {
    if (argument.empty()) {
      continue;
    }
    if (open_ready_ && open_channel_) {
      open_channel_->InvokeMethod(
          "open", std::make_unique<flutter::EncodableValue>(argument));
    } else {
      pending_open_.push_back(argument);
    }
  }
}

// `takePending` returns, once, what arrived before Dart was ready and marks
// Dart as listening.
void FlutterWindow::HandleOpenCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "takePending") {
    result->NotImplemented();
    return;
  }
  flutter::EncodableList pending;
  for (const std::string& argument : pending_open_) {
    pending.push_back(flutter::EncodableValue(argument));
  }
  pending_open_.clear();
  open_ready_ = true;
  result->Success(flutter::EncodableValue(pending));
}
