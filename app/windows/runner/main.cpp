#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>
#include <cwchar>
#include <cwctype>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

static const wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
static const wchar_t kWindowTitle[] = L"BlackholeCast";

// Logs to the debugger (DebugView); there is no UI text here (the app's
// strings are localized, and this process has no Flutter engine).
static void Log(const wchar_t *message) {
  ::OutputDebugStringW(L"BlackholeCast single instance: ");
  ::OutputDebugStringW(message);
  ::OutputDebugStringW(L"\n");
}

// One instance (S17) per installed copy of the program. The mutex is per user
// session and lives as long as the process; its handle is never closed. Its
// name ends with a hash of this executable's path: the Store package and the
// sideload test package (different folders, same window class and title) each
// get their own mutex, so one never takes the other for a running instance.
// (An update that moves the program to a new folder starts a new name; the
// old version is closed by the update.) The guarantee is per path: two
// versions of the same package running at once would hold different mutexes.
// When the path cannot be read whole (the call fails, or the buffer is too
// small and the path is cut) the fixed name without a hash is used, which is
// the behaviour from before the hash, and the reason is logged.
static std::wstring SingleInstanceMutexName() {
  const std::wstring fixed = L"Local\\com.blackholecast.app.SingleInstance";
  std::vector<wchar_t> path(32768);
  const DWORD size = static_cast<DWORD>(path.size());
  const DWORD length = ::GetModuleFileNameW(nullptr, path.data(), size);
  if (length == 0 || length >= size) {
    Log(L"the executable path could not be read whole; fixed mutex name");
    return fixed;
  }
  // FNV-1a, 64 bits: the standard offset basis and prime.
  unsigned long long hash = 14695981039346656037ULL;
  for (DWORD i = 0; i < length; ++i) {
    hash ^= static_cast<unsigned long long>(::towlower(path[i]));
    hash *= 1099511628211ULL;
  }
  wchar_t suffix[17];
  ::swprintf(suffix, 17, L"%016llx", hash);
  return fixed + L"." + suffix;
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

// The first window of class and title that belongs to our own executable, or
// null. Another package of the program (Store and sideload test) has windows
// with the same class and title: they are skipped.
static HWND FindOurWindow() {
  HWND window = nullptr;
  while ((window = ::FindWindowExW(nullptr, window, kWindowClass,
                                   kWindowTitle)) != nullptr) {
    if (IsOurWindow(window)) {
      return window;
    }
    Log(L"skipping a window of the same name that is not ours");
  }
  return nullptr;
}

// True when another instance of this copy of the program runs: it owns the
// mutex (named after this executable's path, see above). When the mutex
// cannot be created nothing says who owns it, and starting a second window
// would break the one-instance rule while exiting would leave the user
// without the app, so a window of our own is looked for: one found means
// another instance, none means this is the first.
static bool AnotherInstanceRuns() {
  const std::wstring name = SingleInstanceMutexName();
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, name.c_str());
  // Read at once: nothing between the call and here may change it.
  const DWORD error = ::GetLastError();
  if (mutex == nullptr) {
    Log(L"the instance mutex could not be created; looking for our window");
    return FindOurWindow() != nullptr;
  }
  return error == ERROR_ALREADY_EXISTS;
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

// The arguments of this launch, for the running instance (warm) and for this
// process's own window (cold), so both agree: a file path is made absolute
// here (the other process has another working directory), a URL or a flag
// stays as it is. Empty arguments are dropped.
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
      // A file argument is made absolute; when that fails the relative path
      // is never passed on (the other process would read it against its own
      // working directory): the argument is dropped.
      const DWORD needed =
          ::GetFullPathNameW(argument.c_str(), 0, nullptr, nullptr);
      std::wstring full(needed, L'\0');
      const DWORD written =
          needed > 0 ? ::GetFullPathNameW(argument.c_str(), needed,
                                          full.data(), nullptr)
                     : 0;
      if (written == 0 || written >= needed) {
        Log(L"a file argument could not be made absolute; dropped");
        continue;
      }
      full.resize(written);
      argument = full;
    }
    const std::string utf8 = Utf8FromUtf16(argument.c_str());
    if (utf8.empty()) {
      Log(L"an argument is not valid UTF-16; dropped");
      continue;
    }
    result.push_back(utf8);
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
    HWND existing = FindOurWindow();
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
  Log(L"no window of the running instance appeared within 5 s; the arguments of this launch were lost");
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
  const std::vector<std::string> launch_arguments = ArgumentsToForward();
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
