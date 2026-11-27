import Cocoa
import FlutterMacOS

/// The main window (T3b): title, minimum and first-launch size, the remembered
/// frame (AppKit's frame autosave, stored locally in UserDefaults, never
/// synced) and the `blackholecast/window` channel the player-only mode uses.
class MainFlutterWindow: NSWindow {
  static let autosaveName = "BlackholeCastMainWindow"
  static let minContent = NSSize(width: 360, height: 480)
  static let defaultContent = NSSize(width: 1280, height: 820)
  static let playerOnlyContent = NSSize(width: 360, height: 600)

  /// The frame to go back to when player-only mode ends (nil outside it).
  private var savedFrame: NSRect?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    RegisterGeneratedPlugins(registry: flutterViewController)

    title = "BlackholeCast"
    contentMinSize = MainFlutterWindow.minContent
    // The frame is remembered by the autosave below, not by window restoration.
    isRestorable = false
    restoreOrCenterFrame()

    let channel = FlutterMethodChannel(
      name: "blackholecast/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      let enabled = call.arguments as? Bool
      switch call.method {
      case "setPlayerOnly":
        guard let enabled = enabled else { return result(FlutterError(code: "bad-args", message: "bool expected", details: nil)) }
        self.setPlayerOnly(enabled)
        result(nil)
      case "setAlwaysOnTop":
        guard let enabled = enabled else { return result(FlutterError(code: "bad-args", message: "bool expected", details: nil)) }
        self.level = enabled ? .floating : .normal
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  /// Uses the remembered frame when it still fits a current screen, else the
  /// default size centred on the main screen; then keeps remembering it.
  private func restoreOrCenterFrame() {
    let saved = setFrameUsingName(MainFlutterWindow.autosaveName)
    if !saved || !fitsAScreen(frame) {
      let size = frameRect(forContentRect: NSRect(origin: .zero, size: MainFlutterWindow.defaultContent)).size
      setFrame(NSRect(origin: .zero, size: size), display: false)
      if let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
        var fitted = frame
        fitted.size.width = min(fitted.width, area.width)
        fitted.size.height = min(fitted.height, area.height)
        setFrame(fitted, display: false)
      }
      center()
    }
    setFrameAutosaveName(MainFlutterWindow.autosaveName)
  }

  /// Whether most of [rect] (at least 100 x 100 pt) is on some screen.
  private func fitsAScreen(_ rect: NSRect) -> Bool {
    for screen in NSScreen.screens {
      let part = screen.visibleFrame.intersection(rect)
      if !part.isNull && part.width >= 100 && part.height >= 100 { return true }
    }
    return false
  }

  private func setPlayerOnly(_ on: Bool) {
    if on {
      // A full-screen window is left alone (the layout still switches).
      if savedFrame != nil || styleMask.contains(.fullScreen) { return }
      savedFrame = frame
      // Do not remember the small frame as the window's own.
      setFrameAutosaveName("")
      let size = frameRect(forContentRect: NSRect(origin: .zero, size: MainFlutterWindow.playerOnlyContent)).size
      // Keep the top-left corner, then move it back onto the screen.
      var target = NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
      if let area = (screen ?? NSScreen.main)?.visibleFrame {
        target.size.width = min(target.width, area.width)
        target.size.height = min(target.height, area.height)
        target.origin.x = min(max(target.minX, area.minX), area.maxX - target.width)
        target.origin.y = min(max(target.minY, area.minY), area.maxY - target.height)
      }
      setFrame(target, display: true, animate: true)
    } else {
      guard let frame = savedFrame else { return }
      savedFrame = nil
      level = .normal
      var target = frame
      if !fitsAScreen(target), let area = (screen ?? NSScreen.main)?.visibleFrame {
        target.origin.x = min(max(target.minX, area.minX), area.maxX - min(target.width, area.width))
        target.origin.y = min(max(target.minY, area.minY), area.maxY - min(target.height, area.height))
      }
      setFrame(target, display: true, animate: true)
      setFrameAutosaveName(MainFlutterWindow.autosaveName)
    }
  }
}
