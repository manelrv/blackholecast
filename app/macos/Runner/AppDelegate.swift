import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  // An .opml file opened with the app (Finder, Open With, the Dock icon): at
  // launch or while running. OpmlOpenBridge keeps it until Dart listens.
  // A `blackholecast://share/<code>` URL (the registered scheme) arrives here
  // too: AppKit's own handler of the get-URL Apple event calls this method,
  // so no handler of ours is installed and the file path above is untouched.
  // Each bridge ignores what is not its own kind.
  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      OpmlOpenBridge.shared.open(url: url)
      ShareOpenBridge.shared.open(url: url)
    }
  }

  // A tap on `https://share.blackholecast.com/<code>` (an associated domain)
  // arrives as a browsing-web user activity, at launch or while running.
  // Other activities go on to Flutter's plugins as before.
  override func application(
    _ application: NSApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void
  ) -> Bool {
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
      let url = userActivity.webpageURL
    {
      return ShareOpenBridge.shared.open(url: url)
    }
    return super.application(
      application, continue: userActivity, restorationHandler: restorationHandler)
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

/// Carries a share link the app was opened with to Dart
/// (lib/data/share/incoming_share_source.dart): `https://share.blackholecast.com/<code>`
/// (an associated domain, so it arrives as a browsing-web user activity) or
/// `blackholecast://share/<code>` (the registered URL scheme, the fallback of
/// the share page's button). Kept in this file so the Xcode project needs no
/// new source entry.
///
/// One method channel, `blackholecast/share_open`, the same contract as iOS
/// and Android:
/// - Swift -> Dart `open(url)`: a link arrived while Dart listens.
/// - Dart -> Swift `takePending`: returns (and clears) the links that arrived
///   before Dart was ready (cold start) and marks Dart as listening.
/// Each link goes through exactly one of the two paths. Only the scheme and
/// host are checked here (any other URL, including other `blackholecast://`
/// hosts, is ignored); Dart validates the code (`parseShareLink`).
final class ShareOpenBridge {
  static let shared = ShareOpenBridge()

  /// Must equal `shareHost` in lib/domain/share_link.dart.
  private static let host = "share.blackholecast.com"

  /// Sends one link to Dart. Set by `attach`; tests set their own.
  var send: ((String) -> Void)?

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private(set) var pending: [String] = []

  init() {}

  /// Registers the channel on the main window's engine (MainFlutterWindow).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/share_open", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takePending" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.takePending() ?? [String]())
    }
    self.channel = channel
    send = { [weak channel] link in channel?.invokeMethod("open", arguments: link) }
  }

  /// Dart starts listening: the links that waited, once.
  func takePending() -> [String] {
    dartReady = true
    let links = pending
    pending = []
    return links
  }

  /// A URL was opened: a share link is sent now or kept until Dart asks;
  /// anything else is ignored. Returns whether it was a share link.
  @discardableResult
  func open(url: URL) -> Bool {
    guard ShareOpenBridge.isShareLink(url) else { return false }
    let text = url.absoluteString
    if dartReady, let send {
      send(text)
    } else {
      pending.append(text)
    }
    return true
  }

  static func isShareLink(_ url: URL) -> Bool {
    let host = url.host?.lowercased()
    switch url.scheme?.lowercased() {
    case "https": return host == ShareOpenBridge.host
    case "blackholecast": return host == "share"
    default: return false
    }
  }
}

/// One file handed to Dart: its path and the token of this delivery. Dart
/// gives the token back when it is done with the file.
struct Delivery: Equatable {
  let path: String
  let token: Int
}

/// The security-scoped accesses given to files handed to Dart. Every delivery
/// of a file gets a token, whether the system granted the access or not (a
/// "no-grant" slot), and Dart settles a delivery by its token: exactly that
/// delivery's grant is stopped, once, whatever order deliveries of the same
/// path settle in; a delivery without a grant stops nothing. An unknown or
/// repeated token does nothing.
struct ScopedAccessLedger {
  private var urls: [Int: URL] = [:]
  private var granted: Set<Int> = []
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

  /// Records a delivery of [url], starting the access.
  mutating func acquire(_ url: URL) -> Delivery {
    next += 1
    urls[next] = url
    if start(url) { granted.insert(next) }
    return Delivery(path: url.path, token: next)
  }

  /// Settles the delivery [token]: stops its grant, if it has one.
  mutating func release(token: Int) {
    guard let url = urls.removeValue(forKey: token) else { return }
    if granted.remove(token) != nil { stop(url) }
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
/// - `blackholecast/file_drop`: `drop({files: [{path, token}]})` to Dart; from
///   Dart `takePending` (the drops that came before Dart listened, once, as
///   lists of `{files: [{path, token}]}`; it also marks Dart as listening, so
///   no drop is lost), `release({token})` (Dart no longer needs the file of
///   that delivery) and `unavailable` (Dart will never listen: the start-up
///   error screen; drops are refused from then on).
/// - `blackholecast/file_drop_hover`: `hover(Bool)` to Dart, files are (true)
///   or are no longer (false) over the window. A channel of its own and never
///   kept: a hover must not push a drop out of the engine's channel buffer.
/// Read access: a drop grants it only while a scoped access is held. Drops
/// that wait for Dart are kept as plain URLs, with no grant; a grant is
/// started only when a file is handed to Dart (`takePending` or a warm
/// delivery), stopped when Dart releases the delivery's token (imported,
/// refused or failed) or at once if that hand-over fails, and every one still held is
/// stopped when the app terminates (`terminate`).
final class FileDropBridge {
  static let shared = FileDropBridge()

  /// Sends one drop to Dart; calls back with whether Dart took it. Set by
  /// `attach`; tests set their own.
  var send: ((_ files: [Delivery], _ done: @escaping (Bool) -> Void) -> Void)?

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

  private static func payload(_ files: [Delivery]) -> [[String: Any]] {
    files.map { ["path": $0.path, "token": $0.token] }
  }

  /// Registers the channels on the main window's engine (MainFlutterWindow).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/file_drop", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "takePending":
        result(self.takePending().map { ["files": FileDropBridge.payload($0)] })
      case "release":
        if let args = call.arguments as? [String: Any], let token = args["token"] as? Int {
          self.release(token: token)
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
    send = { [weak channel] files, done in
      guard let channel else { return done(false) }
      channel.invokeMethod("drop", arguments: ["files": FileDropBridge.payload(files)]) { reply in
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
    let files = urls.map { access.acquire($0) }
    send(files) { [weak self] taken in
      // Dart did not take them: give back these grants, and only these.
      if !taken { for file in files { self?.access.release(token: file.token) } }
    }
  }

  /// Dart starts listening: the drops that waited, each file with its grant.
  func takePending() -> [[Delivery]] {
    dartReady = true
    let drops = pending
    pending = []
    return drops.map { urls in urls.map { access.acquire($0) } }
  }

  /// Dart is done with the file of the delivery [token].
  func release(token: Int) {
    access.release(token: token)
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
