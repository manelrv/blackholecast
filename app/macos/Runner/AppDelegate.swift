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

  override func applicationWillTerminate(_ notification: Notification) {
    FileDropBridge.shared.terminate()
    super.applicationWillTerminate(notification)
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

/// The security-scoped accesses given to files handed to Dart. Every delivery
/// of a file gets a token, whether the system granted the access or not (a
/// "no-grant" slot): a grant is stopped exactly once, by its token, so a
/// failed hand-over can never release another delivery's grant of the same
/// path. Dart releases by path (it does not know tokens): that settles the
/// oldest delivery of the path, the one it settles first, and a delivery
/// without a grant is settled without stopping anything.
struct ScopedAccessLedger {
  private var urls: [Int: URL] = [:]
  private var granted: Set<Int> = []
  private var order: [String: [Int]] = [:]
  private var next = 0
  private let start: (URL) -> Bool
  private let stop: (URL) -> Void

  init(
    start: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
    stop: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
  ) {
    self.start = start
    self.stop = stop
  }

  /// Records a delivery of [url], starting the access; returns its token.
  /// When the system does not grant it the delivery still has its slot, and
  /// nothing will be stopped for it.
  mutating func acquire(_ url: URL) -> Int {
    next += 1
    urls[next] = url
    if start(url) { granted.insert(next) }
    order[url.path, default: []].append(next)
    return next
  }

  /// Settles the delivery [token]: stops its grant, if it has one. A token
  /// already settled does nothing.
  mutating func release(token: Int) {
    guard let url = urls.removeValue(forKey: token) else { return }
    order[url.path]?.removeAll { $0 == token }
    if order[url.path]?.isEmpty == true { order[url.path] = nil }
    if granted.remove(token) != nil { stop(url) }
  }

  /// Settles the oldest delivery of [path], when there is one.
  mutating func release(path: String) {
    if let token = order[path]?.first { release(token: token) }
  }

  /// Settles every delivery still open.
  mutating func releaseAll() {
    for token in urls.keys.sorted() { release(token: token) }
  }

  /// Grants held (deliveries whose access was started and not stopped).
  var heldCount: Int { granted.count }
}

/// Files dropped on the window that are not an `.opml` or `.zip` (those go
/// through `OpmlOpenBridge`): audio for My files, any other file for Dart to
/// refuse. Native <-> Dart, lib/data/file_drop/method_channel_file_drop_source.dart:
/// - `blackholecast/file_drop`: `drop({paths: [String]})` to Dart; from Dart
///   `takePending` (the drops that came before Dart listened, once; it also
///   marks Dart as listening, so no drop is lost), `release({path})` (Dart no
///   longer needs that file) and `unavailable` (Dart will never listen: the
///   start-up error screen; drops are refused from then on).
/// - `blackholecast/file_drop_hover`: `hover(Bool)` to Dart, files are (true)
///   or are no longer (false) over the window. A channel of its own and never
///   kept: a hover must not push a drop out of the engine's channel buffer.
/// Read access: a drop grants it only while a scoped access is held. Drops
/// that wait for Dart are kept as plain URLs, with no grant; a grant is
/// started only when a file is handed to Dart (`takePending` or a warm
/// delivery), stopped when Dart releases the path (imported, refused or
/// failed) or at once if that hand-over fails, and every one still held is
/// stopped when the app terminates (`terminate`).
final class FileDropBridge {
  static let shared = FileDropBridge()

  /// Sends one drop to Dart; calls back with whether Dart took it. Set by
  /// `attach`; tests set their own.
  var send: ((_ paths: [String], _ done: @escaping (Bool) -> Void) -> Void)?

  private var channel: FlutterMethodChannel?
  private var hoverChannel: FlutterMethodChannel?
  private var hovering = false
  private var dartReady = false
  private(set) var available = true
  private var pending: [[URL]] = []
  private var access: ScopedAccessLedger

  init(access: ScopedAccessLedger = ScopedAccessLedger()) {
    self.access = access
  }

  /// Whether the window takes audio drops: not once Dart said it never will.
  var accepts: Bool { available }

  var heldGrants: Int { access.heldCount }
  var pendingDrops: Int { pending.count }

  /// Registers the channels on the main window's engine (MainFlutterWindow).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/file_drop", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "takePending":
        result(self.takePending().map { ["paths": $0] })
      case "release":
        if let args = call.arguments as? [String: Any], let path = args["path"] as? String {
          self.release(path: path)
        }
        result(nil)
      case "unavailable":
        self.markUnavailable()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    send = { [weak channel] paths, done in
      guard let channel else { return done(false) }
      channel.invokeMethod("drop", arguments: ["paths": paths]) { reply in
        done(!(reply is FlutterError) && (reply as AnyObject?) !== FlutterMethodNotImplemented)
      }
    }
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

  /// A drop: handed to Dart now when it listens (with a grant for each file),
  /// else kept, with no grant, until it asks.
  func drop(urls: [URL]) {
    guard available, !urls.isEmpty else { return }
    guard dartReady, let send else {
      pending.append(urls)
      return
    }
    let tokens = urls.map { access.acquire($0) }
    send(urls.map { $0.path }) { [weak self] taken in
      // Dart did not take them: give back these grants, and only these.
      if !taken { for token in tokens { self?.access.release(token: token) } }
    }
  }

  /// Dart starts listening: the drops that waited, each file with its grant.
  func takePending() -> [[String]] {
    dartReady = true
    let drops = pending
    pending = []
    return drops.map { urls in
      for url in urls { _ = access.acquire(url) }
      return urls.map { $0.path }
    }
  }

  func release(path: String) {
    access.release(path: path)
  }

  /// Dart will never listen (it shows the start-up error): drop what waits
  /// and refuse every drop from now on, so nothing is granted or kept.
  func markUnavailable() {
    available = false
    pending = []
  }

  /// The app is quitting: give back every grant still held.
  func terminate() {
    pending = []
    access.releaseAll()
  }
}
