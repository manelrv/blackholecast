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

  /// The file a drop on the window carries, when it is exactly one `.opml` or
  /// `.zip` file; nil otherwise (several items, a folder, other types). Pure:
  /// no file access.
  static func acceptedDrop(_ urls: [URL]) -> URL? {
    guard urls.count == 1, let url = urls.first, url.isFileURL,
      !url.hasDirectoryPath
    else { return nil }
    switch url.pathExtension.lowercased() {
    case "opml", "zip": return url
    default: return nil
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

  /// A file dropped on the window: sent like a file opened with the app (the
  /// drop grants access, read under security scope). Dart tells a `.zip` from
  /// an OPML by the name. Returns whether the drop was accepted.
  @discardableResult
  func drop(urls: [URL]) -> Bool {
    guard let url = OpmlOpenBridge.acceptedDrop(urls) else { return false }
    open(url: url)
    return true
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
