#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

// One instance (S17). The mutex is per user session and lives as long as the
// process; its handle is never closed.
static const wchar_t kSingleInstanceMutex[] =
    L"Local\\com.blackholecast.app.SingleInstance";
static const wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
static const wchar_t kWindowTitle[] = L"BlackholeCast";

// True when another instance owns the mutex.
static bool AnotherInstanceRuns() {
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutex);
  return mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS;
}

// Brings the running instance's window to the front, restoring it when
// minimized. The first instance may still be starting: wait for its window
// for a few seconds. A window that is not shown yet shows itself with the
// first frame, so it is left alone.
static void BringExistingWindowToFront() {
  for (int attempt = 0; attempt < 50; ++attempt) {
    HWND existing = ::FindWindowW(kWindowClass, kWindowTitle);
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      }
      if (::IsWindowVisible(existing)) {
        ::SetForegroundWindow(existing);
      }
      return;
    }
    ::Sleep(100);
  }
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (AnotherInstanceRuns()) {
    BringExistingWindowToFront();
    return EXIT_SUCCESS;
  }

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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // 1280x720 dp, centred on the work area of the primary monitor (smaller if
  // the screen is).
  const POINT zero = {0, 0};
  HMONITOR monitor = ::MonitorFromPoint(zero, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info = {sizeof(MONITORINFO)};
  ::GetMonitorInfo(monitor, &monitor_info);
  const double scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  const RECT work = monitor_info.rcWork;
  const unsigned int width = static_cast<unsigned int>(std::min(
      1280.0, (work.right - work.left) / scale - 40));
  const unsigned int height = static_cast<unsigned int>(std::min(
      720.0, (work.bottom - work.top) / scale - 40));
  Win32Window::Point origin(
      static_cast<unsigned int>(work.left / scale +
                                ((work.right - work.left) / scale - width) / 2),
      static_cast<unsigned int>(work.top / scale +
                                ((work.bottom - work.top) / scale - height) / 2));
  Win32Window::Size size(width, height);
  if (!window.Create(L"BlackholeCast", origin, size)) {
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
