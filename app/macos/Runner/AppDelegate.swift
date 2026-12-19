import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  // An .opml file opened with the app (Finder, Open With, the Dock icon): at
  // launch or while running. OpmlOpenBridge keeps it until Dart listens.
  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      OpmlOpenBridge.shared.open(url: url)
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Carries an .opml file the user opened with the app to Dart
/// (lib/data/opml/incoming_opml_source.dart). Kept in this file so the Xcode
/// project needs no new source entry.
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

  /// The same limit as `dataImportMaxArchiveBytes` in
  /// lib/domain/data_import.dart (a data export ZIP).
  private static let maxArchiveBytes = 256 * 1024 * 1024

  /// What a drop on the window carries: at most one `.opml` or `.zip` file
  /// (`archive`, sent like an opened file, read here) and every other file
  /// (`others`, sent to Dart as paths by `FileDropBridge`: Dart decides by
  /// extension what to do with them).
  struct DropPlan {
    let archive: URL?
    let others: [URL]
  }

  /// The plan for a drop, or nil when the window refuses it (no highlight,
  /// nothing sent): nothing dropped, an item that is not a file or is a
  /// folder, or more than one `.opml`/`.zip`. Pure: no file access.
  static func planDrop(_ urls: [URL]) -> DropPlan? {
    guard !urls.isEmpty, urls.allSatisfy({ $0.isFileURL && !$0.hasDirectoryPath })
    else { return nil }
    let archives = urls.filter { isArchive($0) }
    guard archives.count <= 1 else { return nil }
    return DropPlan(archive: archives.first, others: urls.filter { !isArchive($0) })
  }

  private static func isArchive(_ url: URL) -> Bool {
    switch url.pathExtension.lowercased() {
    case "opml", "zip": return true
    default: return false
    }
  }

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [[String: Any]] = []

  private init() {}

  /// Registers the channel on the main window's engine (MainFlutterWindow).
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

  /// A file URL was opened: read it now (the sandbox grants read access to
  /// the files the user opens with the app) and send it, or keep it until
  /// Dart asks. Other URLs are ignored.
  func open(url: URL) {
    guard url.isFileURL else { return }
    let file = OpmlOpenBridge.read(url)
    if dartReady, let channel {
      channel.invokeMethod("open", arguments: file)
    } else {
      pending.append(file)
    }
  }

  private static func read(_ url: URL) -> [String: Any] {
    let name = url.lastPathComponent
    let limit = url.pathExtension.lowercased() == "zip" ? maxArchiveBytes : maxBytes
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      // Bounded even when the size metadata is missing or stale: read at most
      // limit + 1 bytes and reject when there is more.
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: limit + 1) ?? Data()
      if data.count > limit { return ["name": name, "error": "tooLarge"] }
      return ["name": name, "bytes": FlutterStandardTypedData(bytes: data)]
    } catch {
      return ["name": name, "error": "unreadable"]
    }
  }
}

/// The security-scoped accesses a drop's files were given, started when the
/// files are handed to Dart and stopped when Dart says it is done with each
/// one, so every start has exactly one stop. A path dropped twice counts
/// twice. A release of a path nothing holds does nothing.
struct ScopedAccessLedger {
  private var held: [String: (url: URL, count: Int)] = [:]
  private let start: (URL) -> Bool
  private let stop: (URL) -> Void

  init(
    start: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
    stop: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
  ) {
    self.start = start
    self.stop = stop
  }

  /// Starts the access to [url] and remembers it, when the system grants it.
  mutating func acquire(_ url: URL) {
    guard start(url) else { return }
    held[url.path, default: (url, 0)].count += 1
  }

  /// Stops one access to [path].
  mutating func release(_ path: String) {
    guard var entry = held[path] else { return }
    stop(entry.url)
    entry.count -= 1
    held[path] = entry.count > 0 ? entry : nil
  }

  var heldPaths: [String] { held.keys.sorted() }
}

/// Files dropped on the window that are not an `.opml` or `.zip` (those go
/// through `OpmlOpenBridge`): audio for My files, any other file for Dart to
/// refuse. Native <-> Dart, lib/data/file_drop/method_channel_file_drop_source.dart:
/// - `blackholecast/file_drop`: `drop({paths: [String]})` to Dart; from Dart
///   `takePending` (the drops that came before Dart listened, once; it also
///   marks Dart as listening, so no drop is lost) and `release({path})` (Dart
///   no longer needs that file).
/// - `blackholecast/file_drop_hover`: `hover(Bool)` to Dart, files are (true)
///   or are no longer (false) over the window. A channel of its own and never
///   kept: a hover must not push a drop out of the engine's channel buffer.
/// Read access: a drop grants it, but only while a scoped access is held, so
/// one is started for each file handed to Dart and stopped when Dart releases
/// it (imported, refused or failed), or at once if the hand-over fails.
final class FileDropBridge {
  static let shared = FileDropBridge()

  private var channel: FlutterMethodChannel?
  private var hoverChannel: FlutterMethodChannel?
  private var hovering = false
  private var dartReady = false
  private var pending: [[String]] = []
  private var access = ScopedAccessLedger()

  private init() {}

  /// Registers the channels on the main window's engine (MainFlutterWindow).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/file_drop", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "takePending":
        self.dartReady = true
        let drops = self.pending.map { ["paths": $0] }
        self.pending = []
        result(drops)
      case "release":
        if let args = call.arguments as? [String: Any], let path = args["path"] as? String {
          self.access.release(path)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    hoverChannel = FlutterMethodChannel(
      name: "blackholecast/file_drop_hover", binaryMessenger: messenger)
  }

  /// Tells Dart when the drag enters or leaves; repeated calls with the same
  /// value are not sent.
  func hover(_ over: Bool) {
    guard over != hovering else { return }
    hovering = over
    hoverChannel?.invokeMethod("hover", arguments: over)
  }

  /// Hands the files to Dart (or keeps them until it listens), holding the
  /// read access to each until Dart releases it.
  func drop(urls: [URL]) {
    guard !urls.isEmpty else { return }
    for url in urls { access.acquire(url) }
    let paths = urls.map { $0.path }
    guard dartReady, let channel else {
      pending.append(paths)
      return
    }
    channel.invokeMethod("drop", arguments: ["paths": paths]) { [weak self] reply in
      // Dart did not take them: give the access back now.
      if reply is FlutterError || (reply as AnyObject?) === FlutterMethodNotImplemented {
        for path in paths { self?.access.release(path) }
      }
    }
  }
}
