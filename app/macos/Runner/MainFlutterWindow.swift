import Cocoa
import FlutterMacOS
import IOKit.ps
import ServiceManagement

/// The main window (T3b): title, minimum and first-launch size, the remembered
/// frame (AppKit's frame autosave, stored locally in UserDefaults, never
/// synced) and the `blackholecast/window` channel the player-only mode uses.
/// T3d: a unified title bar (transparent, no title text, content under it) and
/// the channel's `startDrag` and `zoom` for the Flutter top bar.
class MainFlutterWindow: NSWindow {
  static let autosaveName = "BlackholeCastMainWindow"
  static let minContent = NSSize(width: 360, height: 480)
  static let defaultContent = NSSize(width: 1280, height: 820)
  static let playerOnlyContent = NSSize(width: 360, height: 600)
  /// Player-only minimum (S8): the title-bar row (52) plus the title, seek bar
  /// and transport (160) with 8 to spare; 320 fits the row's buttons
  /// (lib/ui/shell/player_only_view.dart, `minWindowWidth` / `minWindowHeight`).
  static let playerOnlyMinContent = NSSize(width: 320, height: 220)

  /// The frame to go back to when player-only mode ends (nil outside it).
  private var savedFrame: NSRect?

  /// The `blackholecast/battery` stream (below); kept for the window's life.
  private let batteryStream = BatteryStreamHandler()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    RegisterGeneratedPlugins(registry: flutterViewController)

    // The title stays set (Mission Control, the Window menu) but is not drawn:
    // the Flutter top bar sits under the traffic lights, which stay.
    title = "BlackholeCast"
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    styleMask.insert(.fullSizeContentView)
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
      case "startDrag":
        // From a mouse-drag event of the top bar's empty area: the current
        // event is that drag, which AppKit needs to move the window.
        self.onMain {
          if let event = NSApp.currentEvent { self.performDrag(with: event) }
        }
        result(nil)
      case "zoom":
        self.onMain { self.titleBarDoubleClick() }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // `blackholecast/thermal`: the thermal state, which pauses an on-device
    // transcription job when it is serious or critical
    // (lib/data/transcription/platform_thermal_monitor.dart).
    let thermal = FlutterMethodChannel(
      name: "blackholecast/thermal",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    thermal.setMethodCallHandler { call, result in
      guard call.method == "thermalState" else {
        return result(FlutterMethodNotImplemented)
      }
      // 0 nominal, 1 fair, 2 serious, 3 critical.
      switch ProcessInfo.processInfo.thermalState {
      case .nominal: result(0)
      case .fair: result(1)
      case .serious: result(2)
      case .critical: result(3)
      @unknown default: result(-1)
      }
    }

    // `blackholecast/battery`: battery level, charging and Low Power Mode,
    // which make the automatic transcription queue wait (D50,
    // lib/data/transcription/platform_low_battery_status.dart).
    FlutterEventChannel(
      name: "blackholecast/battery",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setStreamHandler(batteryStream)

    // `blackholecast/login_item`: opening the app at login (S14), the app's
    // own login item (`SMAppService.mainApp`, macOS 13+). `isEnabled` and the
    // result of `setEnabled` are what the system says, not what was asked.
    let loginItem = FlutterMethodChannel(
      name: "blackholecast/login_item",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    loginItem.setMethodCallHandler { call, result in
      guard #available(macOS 13.0, *) else {
        // macOS 12: no login item.
        return result(call.method == "isSupported" || call.method == "isEnabled" ? false : FlutterMethodNotImplemented)
      }
      let service = SMAppService.mainApp
      switch call.method {
      case "isSupported":
        result(true)
      case "isEnabled":
        result(service.status == .enabled)
      case "setEnabled":
        guard let enabled = call.arguments as? Bool else {
          return result(FlutterError(code: "bad-args", message: "bool expected", details: nil))
        }
        do {
          if enabled {
            try service.register()
          } else {
            try service.unregister()
          }
          result(service.status == .enabled)
        } catch {
          result(FlutterError(code: "login-item-failed", message: error.localizedDescription, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // `blackholecast/opml_open`: .opml files opened with the app
    // (AppDelegate.swift, lib/data/opml/incoming_opml_source.dart).
    OpmlOpenBridge.shared.attach(messenger: flutterViewController.engine.binaryMessenger)
    // Share links (S8 of share-links); see ShareOpenBridge in AppDelegate.swift.
    ShareOpenBridge.shared.attach(messenger: flutterViewController.engine.binaryMessenger)

    // `blackholecast/file_drop`: the other files dropped on the window
    // (audio for My files), see FileDropBridge in AppDelegate.swift.
    FileDropBridge.shared.attach(messenger: flutterViewController.engine.binaryMessenger)

    // Files dragged onto the window: see the extension below.
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
  }

  /// Runs [work] now when already on the main thread, else on it.
  private func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }

  /// A double click on the title bar zooms, the macOS default. The user's
  /// System Settings choice (AppleActionOnDoubleClick) is a global
  /// preference that no required-reason declaration covers (D40), so it is
  /// not read.
  private func titleBarDoubleClick() {
    zoom(nil)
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
      contentMinSize = MainFlutterWindow.playerOnlyMinContent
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
      contentMinSize = MainFlutterWindow.minContent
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

/// Drag destination: files dropped on the window. An `.opml` or a data export
/// `.zip` goes to `OpmlOpenBridge` (AppDelegate.swift), the same path as Open
/// With; every other file goes to `FileDropBridge` as a path, and Dart decides
/// (My files takes audio and refuses the rest naming the extension). A drop
/// with a folder, or with several `.opml`/`.zip`, is refused, so the window
/// shows no drop highlight.
extension MainFlutterWindow: NSDraggingDestination {
  private func droppedURLs(_ sender: NSDraggingInfo) -> [URL] {
    let objects = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true])
    return (objects as? [URL]) ?? []
  }

  /// Audio drops are refused once Dart said it never listens (start-up error);
  /// a lone .opml/.zip still goes its own way.
  private func accepts(_ plan: OpmlOpenBridge.DropPlan) -> Bool {
    return plan.others.isEmpty || FileDropBridge.shared.accepts
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let plan = OpmlOpenBridge.planDrop(droppedURLs(sender)), accepts(plan) else { return [] }
    FileDropBridge.shared.hover(true)
    return .copy
  }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let plan = OpmlOpenBridge.planDrop(droppedURLs(sender)), accepts(plan) else { return [] }
    return .copy
  }

  func draggingExited(_ sender: NSDraggingInfo?) {
    FileDropBridge.shared.hover(false)
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    FileDropBridge.shared.hover(false)
    guard let plan = OpmlOpenBridge.planDrop(droppedURLs(sender)), accepts(plan) else { return false }
    if let archive = plan.archive { OpmlOpenBridge.shared.open(url: archive) }
    FileDropBridge.shared.drop(urls: plan.others)
    return true
  }
}

/// The power state for `blackholecast/battery`: a map with `percent` (the
/// internal battery's charge, 0 to 100; null on a Mac without one),
/// `charging` (on AC power or charging) and `lowPowerMode`. It is sent when
/// listening starts and whenever the power source changes (IOKit's run loop
/// source) or Low Power Mode is switched (`NSProcessInfoPowerStateDidChange`),
/// so no polling is needed. Whether that counts as low is Dart's rule.
final class BatteryStreamHandler: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var source: CFRunLoopSource?
  private var observer: NSObjectProtocol?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    observer = NotificationCenter.default.addObserver(
      forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
    ) { [weak self] _ in self?.send() }
    let context = Unmanaged.passUnretained(self).toOpaque()
    if let created = IOPSNotificationCreateRunLoopSource({ context in
      guard let context = context else { return }
      Unmanaged<BatteryStreamHandler>.fromOpaque(context).takeUnretainedValue().send()
    }, context)?.takeRetainedValue() {
      source = created
      CFRunLoopAddSource(CFRunLoopGetMain(), created, .commonModes)
    }
    send()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    if let observer = observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    source = nil
    sink = nil
    return nil
  }

  fileprivate func send() {
    guard let sink = sink else { return }
    var percent: Int?
    var charging = false
    let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
    let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
    for item in sources {
      guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
        description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
      else { continue }
      if let current = description[kIOPSCurrentCapacityKey] as? Int,
        let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0
      {
        percent = current * 100 / maximum
      }
      charging =
        description[kIOPSIsChargingKey] as? Bool == true
        || description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
    }
    sink([
      "percent": percent as Any? ?? NSNull(),
      "charging": charging,
      "lowPowerMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
    ])
  }
}
