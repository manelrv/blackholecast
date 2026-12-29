// Helper for run-macos.sh, compiled by it with swiftc.
//
//   macos_window frame        prints the AppKit frame autosave string of a
//                             1440x900 pt window centred on the built-in
//                             display: "x y w h sx sy sw sh"
//   macos_window anchor      opens a small focused window on the built-in
//                             display and keeps it until killed: AppKit
//                             places a restored window relative to the screen
//                             with the focused window (NSScreen.main), so the
//                             app is started while this one has the focus
//   macos_window id <pid>     prints the window number of the largest normal
//                             window of process <pid> (for screencapture -l)
//
// Needs no Accessibility permission: it only reads screens and the window
// list.
import AppKit

let width: CGFloat = 1440
let height: CGFloat = 900

func fail(_ message: String) -> Never {
  FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
  exit(1)
}

func builtInScreen() -> NSScreen {
  let builtIn = NSScreen.screens.first { screen in
    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    else { return false }
    return CGDisplayIsBuiltin(number.uint32Value) != 0
  }
  guard let screen = builtIn else { fail("no built-in display (is the lid closed?)") }
  return screen
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "frame":
  let screen = builtInScreen()
  guard screen.backingScaleFactor == 2 else {
    fail("the built-in display is not at 2x (scale \(screen.backingScaleFactor))")
  }
  let area = screen.visibleFrame
  guard area.width >= width, area.height >= height else {
    fail("the built-in display's visible area \(Int(area.width))x\(Int(area.height)) pt is smaller than 1440x900 pt")
  }
  let x = (area.minX + (area.width - width) / 2).rounded(.down)
  let y = (area.minY + (area.height - height) / 2).rounded(.down)
  print("\(Int(x)) \(Int(y)) \(Int(width)) \(Int(height)) \(Int(area.minX)) \(Int(area.minY)) \(Int(area.width)) \(Int(area.height)) ")
case "anchor":
  let screen = builtInScreen()
  let app = NSApplication.shared
  app.setActivationPolicy(.regular)
  let area = screen.visibleFrame
  let window = NSWindow(
    contentRect: NSRect(x: area.midX - 100, y: area.midY - 50, width: 200, height: 100),
    styleMask: [.titled], backing: .buffered, defer: false, screen: screen)
  window.title = "screenshots anchor"
  window.makeKeyAndOrderFront(nil)
  app.activate(ignoringOtherApps: true)
  app.run()
case "id":
  guard args.count > 2, let pid = Int(args[2]) else { fail("usage: macos_window id <pid>") }
  let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
  let own = windows.filter {
    ($0[kCGWindowOwnerPID as String] as? Int) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
  }
  func area(_ window: [String: Any]) -> CGFloat {
    guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return 0 }
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
  }
  guard let main = own.max(by: { area($0) < area($1) }),
    let number = main[kCGWindowNumber as String] as? Int
  else { fail("no window for process \(pid)") }
  print(number)
default:
  fail("usage: macos_window frame | anchor | id <pid>")
}
