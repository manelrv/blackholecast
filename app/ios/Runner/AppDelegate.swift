import Flutter
import UIKit
import os
import UserNotifications
import flutter_local_notifications
import flutter_secure_storage_darwin
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// The one Flutter engine of the app (see `startEngine`).
  private var engine: FlutterEngine?
  /// `blackholecast/storage`: free space and backup exclusion for the
  /// on-device transcription models (lib/data/transcription/device_storage.dart).
  private var storageChannel: FlutterMethodChannel?
  /// `blackholecast/thermal`: the device thermal state, which pauses an
  /// on-device transcription job when it is serious or critical
  /// (lib/data/transcription/platform_thermal_monitor.dart).
  private var thermalChannel: FlutterMethodChannel?
  /// `blackholecast/log`: writes a line to the device log with os_log as a
  /// public string. In release builds Dart's stdout does not reach the iOS
  /// syslog (lib/data/transcription/device_log.dart).
  private var logChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Background refresh (S8). The identifier matches Info.plist
    // (BGTaskSchedulerPermittedIdentifiers) and `backgroundRefreshTask` in
    // lib/data/background/workmanager_refresh_scheduler.dart. With the scene
    // lifecycle the plugin registers after this method returns, so the launch
    // handlers are registered here (workmanager README).
    WorkmanagerPlugin.registerPeriodicTask(withIdentifier: "com.blackholecast.app.refresh")
    WorkmanagerPlugin.registerLaunchHandlers()
    // The background engine registers ONLY the plugins the refresh worker
    // uses (keychain, notifications). Never audio_service, just_audio,
    // audio_session, background_downloader and the rest: audio_service binds
    // its static iOS handler channel to the first registrar, so a
    // worker-first launch would take the audio handler from the UI engine.
    // WorkmanagerPlugin is not registered either: its register(with:) would
    // overwrite the main binary messenger. The UI engine still registers
    // everything through GeneratedPluginRegistrant (see
    // startEngine). path_provider, sqlite3 and drift
    // need no registration (FFI / native assets).
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      if let registrar = registry.registrar(forPlugin: "FlutterSecureStorageDarwinPlugin") {
        FlutterSecureStorageDarwinPlugin.register(with: registrar)
      }
      if let registrar = registry.registrar(forPlugin: "FlutterLocalNotificationsPlugin") {
        FlutterLocalNotificationsPlugin.register(with: registrar)
      }
    }
    // Required by flutter_local_notifications (README, iOS setup).
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// The app's single Flutter engine, created and started on first use.
  /// Both UI scenes call this when they connect: the phone's window scene
  /// (SceneDelegate) and the CarPlay scene (CarPlaySceneDelegate). A car
  /// launch has no window scene, so the CarPlay scene must be able to start
  /// Dart (main, bootstrapAudio, the audio handler, the CarPlay channel); the
  /// phone's window scene, opened later, attaches its FlutterViewController to
  /// the same engine.
  ///
  /// `run()` comes first: in Flutter 3.50 a message handler set before the
  /// shell exists is not installed (FlutterEngine.mm, setMessageHandler), and
  /// audio_service registers through that path. Plugins and bridges are then
  /// registered synchronously on the main thread, with no async hop: the
  /// platform and UI runners are merged and the Dart VM queues the entry
  /// point, so registration is done before `main()` runs. Registered once, so
  /// audio_service binds to this engine and never to another (see the
  /// workmanager comment in `didFinishLaunchingWithOptions`).
  ///
  /// It is not started in `didFinishLaunchingWithOptions`: a background launch
  /// (BGTask refresh, workmanager) connects no scene and must not run the UI's
  /// `main()`. There is no storyboard-created (implicit) engine: Info.plist has
  /// no storyboard, because an implicit engine would be a second one.
  ///
  /// Returns nil when the engine fails to run. A failed engine is not kept, so
  /// the next scene that connects tries again; callers show a fallback.
  /// Main thread only.
  func startEngine() -> FlutterEngine? {
    if let engine { return engine }
    let engine = FlutterEngine(name: "blackholecast", project: nil, allowHeadlessExecution: true)
    guard engine.run() else {
      os_log("Flutter engine failed to start", type: .error)
      engine.destroyContext()
      return nil
    }
    self.engine = engine
    GeneratedPluginRegistrant.register(with: engine)
    let messenger = engine.binaryMessenger
    // Siri / Shortcuts App Intents (D29); see ShortcutBridge.swift.
    ShortcutBridge.shared.attach(messenger: messenger)
    // Widget buttons (iOS 17+ App Intents); see WidgetCommandBridge.swift.
    WidgetCommandBridge.shared.attach(messenger: messenger)
    // iPadOS 26 window controls inset; see WindowControlsBridge.swift.
    WindowControlsBridge.shared.attach(messenger: messenger)
    // CarPlay lists and playback (S1, S2); see CarPlayBridge.swift. A scene
    // that connected first has queued work; the bridge runs it here.
    CarPlayBridge.shared.attach(messenger: messenger)
    attachStorageChannel(messenger: messenger)
    attachThermalChannel(messenger: messenger)
    attachLogChannel(messenger: messenger)
    // Opened .opml files; see OpmlOpenBridge below and SceneDelegate.swift.
    OpmlOpenBridge.shared.attach(messenger: messenger)
    OpmlOpenBridge.shared.purgeStaleAudio()
    // Share links (S8 of share-links); see ShareOpenBridge below.
    ShareOpenBridge.shared.attach(messenger: messenger)
    return engine
  }

  private func attachLogChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/log", binaryMessenger: messenger)
    let log = OSLog(
      subsystem: Bundle.main.bundleIdentifier ?? "blackholecast", category: "app")
    channel.setMethodCallHandler { call, result in
      guard call.method == "log", let line = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      os_log("%{public}@", log: log, type: .default, line)
      result(nil)
    }
    logChannel = channel
  }

  private func attachThermalChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/thermal", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "thermalState" else {
        result(FlutterMethodNotImplemented)
        return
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
    thermalChannel = channel
  }

  private func attachStorageChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/storage", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard let path = call.arguments as? String else {
        result(FlutterError(code: "bad_args", message: "path expected", details: nil))
        return
      }
      var url = URL(fileURLWithPath: path)
      switch call.method {
      case "freeSpace":
        // What the system would let the app use for important data (it counts
        // space it can purge), as Apple recommends before a large download.
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        result(values?.volumeAvailableCapacityForImportantUsage)
      case "excludeFromBackup":
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
          try url.setResourceValues(values)
          result(nil)
        } catch {
          result(FlutterError(code: "exclude_failed", message: "\(error)", details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    storageChannel = channel
  }
}

/// Carries a file the user opened with the app (Files, Mail, Safari downloads,
/// "Open in" / "Copy to" of the share sheet) to Dart
/// (lib/data/opml/incoming_opml_source.dart): an .opml file as bytes, an audio
/// file (T5) as a scratch copy in the app's caches. Kept in this file so the
/// Xcode project needs no new source entry.
///
/// One method channel, `blackholecast/opml_open`:
/// - Swift -> Dart `open({name, bytes})` or `open({name, error})`: a file
///   arrived while Dart listens (warm start). `error` is `tooLarge` or
///   `unreadable`.
/// - Dart -> Swift `takePending`: returns (and clears) the files that arrived
///   before Dart was ready (cold start) and marks Dart as listening, so every
///   later file is sent with `open`.
/// Each file goes through exactly one of the two paths.
final class OpmlOpenBridge {
  static let shared = OpmlOpenBridge()

  /// The same limit as `opmlMaxBytes` in lib/data/opml/opml_parser.dart.
  private static let maxBytes = 20 * 1024 * 1024

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [[String: Any]] = []

  private init() {}

  /// Registers the channel on the app's engine (AppDelegate).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/opml_open", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takePending" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self else { return result([[String: Any]]()) }
      self.dartReady = true
      let files = self.pending
      self.pending = []
      result(files)
    }
    self.channel = channel
  }

  /// The folder, inside the caches, for the scratch copies of audio. Must
  /// equal `incomingAudioDirName` in lib/domain/opml_files.dart: Dart refuses
  /// any other path.
  private static let audioDirName = "incoming_audio"

  /// Copies run one at a time, off the main thread: audio is large and a share
  /// of several files must not copy them all at once.
  private static let audioQueue = DispatchQueue(
    label: "com.blackholecast.incoming-audio", qos: .userInitiated)

  /// Leftovers of a crash or a kill are removed after this long.
  private static let staleAfter: TimeInterval = 24 * 60 * 60

  /// Removes scratch copies a previous run left behind.
  func purgeStaleAudio() {
    let dir = OpmlOpenBridge.audioDir()
    let files = (try? FileManager.default.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for file in files {
      let date = try? file.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
      if let date, Date().timeIntervalSince(date) > OpmlOpenBridge.staleAfter {
        try? FileManager.default.removeItem(at: file)
      }
    }
  }

  /// A file URL was opened. An .opml file is read now (with security-scoped
  /// access, the file may be in place in another app's container); anything
  /// else is audio for Dart to accept or refuse, and is copied off the main
  /// thread. Either way it is sent, or kept until Dart asks. Other URLs are
  /// ignored.
  func open(url: URL) {
    guard url.isFileURL else { return }
    if OpmlOpenBridge.isOpml(url) {
      deliver(OpmlOpenBridge.read(url))
    } else {
      OpmlOpenBridge.audioQueue.async { [weak self] in
        let file = OpmlOpenBridge.copyAudio(url)
        DispatchQueue.main.async { self?.deliver(file) }
      }
    }
  }

  private func deliver(_ file: [String: Any]) {
    if dartReady, let channel {
      channel.invokeMethod("open", arguments: file)
    } else {
      pending.append(file)
    }
  }

  private static func isOpml(_ url: URL) -> Bool {
    ["opml", "xml"].contains(url.pathExtension.lowercased())
  }

  private static func audioDir() -> URL {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let dir = caches.appendingPathComponent(audioDirName, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// The most one incoming file may weigh, and the most the scratch folder may
  /// hold at once (what waits for Dart to import it plus this file). Over
  /// either the file is refused as `tooLarge` and nothing is copied. Variables
  /// so a build can lower them.
  static var maxFileBytes: Int64 = 2 * 1024 * 1024 * 1024
  static var maxStagedBytes: Int64 = 4 * 1024 * 1024 * 1024

  /// Bytes of the scratch files that are still there.
  private static func stagedBytes() -> Int64 {
    let files = (try? FileManager.default.contentsOfDirectory(
      at: audioDir(), includingPropertiesForKeys: [.fileSizeKey])) ?? []
    return files.reduce(0) { total, file in
      total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
  }

  /// Copies [url] (security-scoped while it is read) to a new scratch file
  /// with a random name; the incoming name is only reported, never used in a
  /// path. Only a regular file is copied (not a folder, and not a link, which
  /// could point anywhere the app can read). A URL inside the app's own
  /// container is refused, except the system's Documents/Inbox (where "Copy
  /// to" and Mail leave their copies, and which is emptied of this file once
  /// it is copied): another app could send a URL of the app's private files to
  /// make the app read them.
  private static func copyAudio(_ url: URL) -> [String: Any] {
    let name = url.lastPathComponent
    let unreadable: [String: Any] = ["name": name, "audio": true, "error": "unreadable"]
    let tooLarge: [String: Any] = ["name": name, "audio": true, "error": "tooLarge"]
    let source = url.resolvingSymlinksInPath().standardizedFileURL
    let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
    let inbox = home + "/Documents/Inbox/"
    let inInbox = source.path.hasPrefix(inbox)
    if source.path.hasPrefix(home + "/") && !inInbox { return unreadable }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    // The URL itself, not what it resolves to: a link is not a regular file.
    guard let values = try? url.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
    ]), values.isRegularFile == true, values.isSymbolicLink != true else {
      return unreadable
    }
    let size = Int64(values.fileSize ?? 0)
    if size > maxFileBytes { return tooLarge }
    // Copies run one at a time on one queue, so what is staged now cannot grow
    // under this copy: the room left is the same for the whole copy.
    let room = min(maxFileBytes, maxStagedBytes - stagedBytes())
    if size > room { return tooLarge }
    let target = audioDir().appendingPathComponent(UUID().uuidString)
    // Streamed with a counted limit: the size the provider declared may be stale
    // or missing, so the copy stops and is deleted at the limit instead of
    // being measured after the whole file was written.
    guard FileManager.default.createFile(atPath: target.path, contents: nil),
      let input = try? FileHandle(forReadingFrom: url),
      let output = try? FileHandle(forWritingTo: target)
    else {
      try? FileManager.default.removeItem(at: target)
      return unreadable
    }
    defer {
      try? input.close()
      try? output.close()
    }
    var total: Int64 = 0
    do {
      while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
        total += Int64(chunk.count)
        if total > room {
          try? FileManager.default.removeItem(at: target)
          return tooLarge
        }
        try output.write(contentsOf: chunk)
      }
      if inInbox { try? FileManager.default.removeItem(at: url) }
      return ["name": name, "audio": true, "path": target.path]
    } catch {
      try? FileManager.default.removeItem(at: target)
      return unreadable
    }
  }

  private static func read(_ url: URL) -> [String: Any] {
    let name = url.lastPathComponent
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      // Bounded even when the size metadata is missing or stale: read at most
      // maxBytes + 1 bytes and reject when there is more.
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
      if data.count > maxBytes { return ["name": name, "error": "tooLarge"] }
      return ["name": name, "bytes": FlutterStandardTypedData(bytes: data)]
    } catch {
      return ["name": name, "error": "unreadable"]
    }
  }
}

/// Carries a share link the app was opened with to Dart
/// (lib/data/share/incoming_share_source.dart): `https://share.blackholecast.com/<code>`
/// (an associated domain, so it arrives as a browsing-web user activity) or
/// `blackholecast://share/<code>` (the fallback of the share page's button).
/// Kept in this file so the Xcode project needs no new source entry.
///
/// One method channel, `blackholecast/share_open`, as the other bridges:
/// - Swift -> Dart `open(url)`: a link arrived while Dart listens.
/// - Dart -> Swift `takePending`: returns (and clears) the links that arrived
///   before Dart was ready (cold start) and marks Dart as listening.
/// Each link goes through exactly one of the two paths. Only the host and
/// scheme are checked here; Dart validates the code (`parseShareLink`).
final class ShareOpenBridge {
  static let shared = ShareOpenBridge()

  /// Must equal `shareHost` in lib/domain/share_link.dart.
  private static let host = "share.blackholecast.com"

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [String] = []

  private init() {}

  /// Registers the channel on the app's engine (AppDelegate.startEngine).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/share_open", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takePending" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self else { return result([String]()) }
      self.dartReady = true
      let urls = self.pending
      self.pending = []
      result(urls)
    }
    self.channel = channel
  }

  /// A URL was opened: a share link is sent now, or kept until Dart asks;
  /// anything else is ignored.
  func open(url: URL) {
    guard ShareOpenBridge.isShareLink(url) else { return }
    let text = url.absoluteString
    if dartReady, let channel {
      channel.invokeMethod("open", arguments: text)
    } else {
      pending.append(text)
    }
  }

  private static func isShareLink(_ url: URL) -> Bool {
    let host = url.host?.lowercased()
    switch url.scheme?.lowercased() {
    case "https": return host == ShareOpenBridge.host
    case "blackholecast": return host == "share"
    default: return false
    }
  }
}
