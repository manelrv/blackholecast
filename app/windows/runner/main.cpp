#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>
#include <cwctype>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

// One instance (S17). The mutex is per user session and lives as long as the
// process; its handle is never closed.
static const wchar_t kSingleInstanceMutex[] =
    L"Local\\com.blackholecast.app.SingleInstance";
static const wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
static const wchar_t kWindowTitle[] = L"BlackholeCast";

// Logs to the debugger (DebugView); there is no UI text here (the app's
// strings are localized, and this process has no Flutter engine).
static void Log(const wchar_t *message) {
  ::OutputDebugStringW(L"BlackholeCast single instance: ");
  ::OutputDebugStringW(message);
  ::OutputDebugStringW(L"\n");
}

// True when another instance runs: it owns the mutex. When the mutex cannot
// be created nothing says who owns it, and starting a second window would
// break the one-instance rule while exiting would leave the user without the
// app, so the running window itself is looked for: one found means another
// instance (the window search that follows then checks that it is ours); none
// means this is the first.
static bool AnotherInstanceRuns() {
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutex);
  if (mutex == nullptr) {
    Log(L"the instance mutex could not be created; looking for a window");
    return ::FindWindowW(kWindowClass, kWindowTitle) != nullptr;
  }
  return ::GetLastError() == ERROR_ALREADY_EXISTS;
}

// True when |window| belongs to a process running the same executable as
// this one: the window class and title alone are not proof, and the
// arguments are only given to our own program.
static bool IsOurWindow(HWND window) {
  DWORD process_id = 0;
  ::GetWindowThreadProcessId(window, &process_id);
  if (process_id == 0) {
    return false;
  }
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (process == nullptr) {
    return false;
  }
  std::vector<wchar_t> other(32768);
  DWORD other_size = static_cast<DWORD>(other.size());
  const BOOL other_ok =
      ::QueryFullProcessImageNameW(process, 0, other.data(), &other_size);
  ::CloseHandle(process);
  std::vector<wchar_t> own(32768);
  DWORD own_size = static_cast<DWORD>(own.size());
  const BOOL own_ok = ::QueryFullProcessImageNameW(::GetCurrentProcess(), 0,
                                                   own.data(), &own_size);
  return other_ok && own_ok && ::_wcsicmp(other.data(), own.data()) == 0;
}

// True when |argument| starts with a URL scheme (two or more characters
// before the first colon: "C:\x" is a drive, a path).
static bool LooksLikeUrl(const std::wstring &argument) {
  const size_t colon = argument.find(L':');
  if (colon == std::wstring::npos || colon < 2 ||
      !::iswalpha(argument[0])) {
    return false;
  }
  for (size_t i = 0; i < colon; ++i) {
    const wchar_t c = argument[i];
    if (!(c < 128 && (::iswalnum(c) || c == L'+' || c == L'-' || c == L'.'))) {
      return false;
    }
  }
  return true;
}

// The arguments of this launch for the running instance: a file path is made
// absolute here (the other process has another working directory), a URL or a
// flag stays as it is. Empty arguments are dropped.
static std::vector<std::string> ArgumentsToForward() {
  std::vector<std::string> result;
  int count = 0;
  wchar_t **argv = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (argv == nullptr) {
    return result;
  }
  for (int i = 1; i < count; ++i) {
    std::wstring argument = argv[i];
    if (argument.empty()) {
      continue;
    }
    if (argument[0] != L'-' && !LooksLikeUrl(argument)) {
      const DWORD needed =
          ::GetFullPathNameW(argument.c_str(), 0, nullptr, nullptr);
      if (needed > 0) {
        std::wstring full(needed, L'\0');
        const DWORD written = ::GetFullPathNameW(argument.c_str(), needed,
                                                 full.data(), nullptr);
        if (written > 0 && written < needed) {
          full.resize(written);
          argument = full;
        }
      }
    }
    const std::string utf8 = Utf8FromUtf16(argument.c_str());
    if (!utf8.empty()) {
      result.push_back(utf8);
    }
  }
  ::LocalFree(argv);
  return result;
}

// Sends this launch's arguments (a double-clicked .opml file, a
// blackholecast:// link: the MSIX file type and protocol registrations start
// the program with them) to the running instance's window as WM_COPYDATA;
// FlutterWindow::MessageHandler validates them and keeps them for Dart. Only
// a window of our own executable gets them, and the receiver's answer is the
// acknowledgment: it returns TRUE after accepting. SendMessageTimeout waits
// for the other process and gives up on one that does not answer. Every
// failure is logged.
static void ForwardArguments(HWND existing) {
  const std::vector<std::string> arguments = ArgumentsToForward();
  if (arguments.empty()) {
    return;
  }
  if (!IsOurWindow(existing)) {
    Log(L"the window found is not ours; the arguments were not sent");
    return;
  }
  std::string payload;
  for (const std::string &argument : arguments) {
    payload.append(argument);
    payload.push_back('\0');
  }
  COPYDATASTRUCT data = {kForwardedArgumentsId,
                         static_cast<DWORD>(payload.size()), payload.data()};
  DWORD_PTR answer = 0;
  if (::SendMessageTimeoutW(existing, WM_COPYDATA, 0,
                            reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                            5000, &answer) == 0) {
    Log(L"the running instance did not answer; the arguments were lost");
  } else if (answer != TRUE) {
    Log(L"the running instance refused the arguments");
  }
}

// Brings the running instance's window to the front, restoring it when
// minimized. This process was just started by the user, so it is the one
// that holds the right to take the foreground: the call is made here, not by
// the other instance. The first instance may still be starting: wait for its
// window for a few seconds. A window that is not shown yet shows itself with
// the first frame, so it is left alone.
//
// Without UI text the user's cues are the window coming forward or, when
// Windows refuses the foreground or the first instance does not answer, its
// taskbar button flashing; every outcome is logged.
static void BringExistingWindowToFront() {
  for (int attempt = 0; attempt < 50; ++attempt) {
    HWND existing = ::FindWindowW(kWindowClass, kWindowTitle);
    if (existing == nullptr) {
      ::Sleep(100);
      continue;
    }
    ForwardArguments(existing);
    if (!::IsWindowVisible(existing)) {
      Log(L"the existing window is not shown yet; left alone");
      return;
    }
    if (::IsIconic(existing)) {
      ::ShowWindow(existing, SW_RESTORE);
    }
    if (::IsHungAppWindow(existing)) {
      Log(L"the existing instance is not responding");
    }
    if (::SetForegroundWindow(existing)) {
      Log(L"brought the existing window to the front");
    } else {
      Log(L"Windows refused the foreground; flashing its taskbar button");
      FLASHWINFO flash = {sizeof(FLASHWINFO), existing,
                          FLASHW_TRAY | FLASHW_TIMERNOFG, 3, 0};
      ::FlashWindowEx(&flash);
    }
    return;
  }
  Log(L"no window of the running instance appeared within 5 s");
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

  // The window gives the arguments to Dart (an .opml file or a link the app
  // was started with) once Dart asks for them.
  const std::vector<std::string> launch_arguments = command_line_arguments;
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.OpenArguments(launch_arguments);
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
