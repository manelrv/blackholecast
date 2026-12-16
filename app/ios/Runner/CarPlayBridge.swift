import Flutter
import MediaPlayer
import UIKit

/// One node of the browse tree, as `children` returns it (see
/// docs/architecture.md, "CarPlay (S1, S2): the Dart channel").
struct CarPlayItem {
  let id: String
  let title: String
  let subtitle: String?
  let playable: Bool
  /// https only (the Dart side drops the rest).
  let artUri: URL?
  /// The app's cached thumbnail of the cover: an absolute path inside the
  /// app's container, when Dart knew the file. Preferred over `artUri`.
  let artPath: String?
  /// 0.0 to 1.0.
  let completion: Double?
  /// The header of the section the item sits under (the Library tab's
  /// Emisoras and Podcasts); nil for no section.
  let section: String?
  /// What an empty tab shows (root tabs only).
  let emptyTitle: String?

  init?(_ map: [String: Any]) {
    guard let id = map["id"] as? String, let title = map["title"] as? String else { return nil }
    self.id = id
    self.title = title
    subtitle = map["subtitle"] as? String
    playable = map["playable"] as? Bool ?? false
    artUri = (map["artUri"] as? String).flatMap(URL.init(string:)).flatMap {
      $0.scheme == "https" ? $0 : nil
    }
    artPath = (map["artPath"] as? String).flatMap(CarPlayBridge.containerFile)
    completion = (map["completion"] as? NSNumber)?.doubleValue
    section = map["section"] as? String
    emptyTitle = map["emptyTitle"] as? String
  }
}

/// The native end of the `blackholecast/carplay` method channel (Dart side:
/// lib/data/carplay/carplay_channel.dart) and the artwork loader of the
/// CarPlay templates. Main thread only.
///
/// The channel lives on the app's single engine's messenger, which
/// AppDelegate.startEngine hands over in `attach` (the CarPlay scene starts
/// the engine when a car launches the app). `whenReady` runs its block at once
/// when the channel exists, otherwise when `attach` is called, so a scene
/// never touches Flutter before it exists. Dart's `ready` call (`onDartReady`)
/// tells the scene when Dart answers `children`.
final class CarPlayBridge {
  static let shared = CarPlayBridge()

  /// Set by the visible CarPlay scene: Dart says the items of `parentId`
  /// changed.
  var onChanged: ((String) -> Void)?
  /// Set by the visible CarPlay scene: Dart registered its side of the channel
  /// and sent `ready`.
  var onDartReady: (() -> Void)?

  /// The latest "playbackOptions" from Dart (speeds and current speed; the
  /// skip intervals go straight to the remote command center).
  private(set) var speeds: [Double] = []
  private(set) var speed: Double = 1
  /// A live station is loaded ("live" in "playbackOptions"): Now Playing has
  /// no rate button and no Up Next or album button.
  private(set) var live = false
  /// Set by the visible CarPlay scene: `live` changed (main thread).
  var onLiveChanged: ((Bool) -> Void)?

  private var channel: FlutterMethodChannel?
  private var waiting: [() -> Void] = []
  private let images = NSCache<NSURL, UIImage>()
  private var loading: [URL: [(UIImage) -> Void]] = [:]
  /// Artwork downloads waiting for a free slot. A list asks for all its
  /// covers at once; dozens of parallel requests to one CDN (iVoox) made it
  /// drop the connection (NSURLErrorNetworkConnectionLost) and lose them all.
  /// Newest first: the list on screen loads before older lists' leftovers.
  private var queued: [(URL, CGSize)] = []
  private var running = 0
  private static let maxDownloads = 4

  private init() {}

  /// Registers the channel on the app's engine (AppDelegate) and runs the
  /// work queued by a scene that connected first.
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/carplay", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "ready" {
        DispatchQueue.main.async { self?.onDartReady?() }
        result(nil)
        return
      }
      if call.method == "playbackOptions" {
        let args = call.arguments as? [String: Any]
        DispatchQueue.main.async { self?.apply(playbackOptions: args) }
        result(nil)
        return
      }
      guard call.method == "changed", let args = call.arguments as? [String: Any],
        let parentId = args["parentId"] as? String
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async { self?.onChanged?(parentId) }
      result(nil)
    }
    self.channel = channel
    let queued = waiting
    waiting = []
    queued.forEach { $0() }
  }

  /// Applies "playbackOptions" (main thread): the skip intervals the car and
  /// the lock screen show, and the speeds the rate button cycles. Malformed
  /// arguments are ignored.
  private func apply(playbackOptions args: [String: Any]?) {
    guard let args else { return }
    let isLive = args["live"] as? Bool ?? false
    if isLive != live {
      live = isLive
      onLiveChanged?(isLive)
    }
    let center = MPRemoteCommandCenter.shared()
    if let back = (args["skipBackSeconds"] as? NSNumber)?.intValue, back > 0 {
      center.skipBackwardCommand.preferredIntervals = [NSNumber(value: back)]
    }
    if let forward = (args["skipForwardSeconds"] as? NSNumber)?.intValue, forward > 0 {
      center.skipForwardCommand.preferredIntervals = [NSNumber(value: forward)]
    }
    if let list = args["speeds"] as? [NSNumber], !list.isEmpty {
      speeds = list.map { $0.doubleValue }
      center.changePlaybackRateCommand.supportedPlaybackRates = list
    }
    if let current = (args["speed"] as? NSNumber)?.doubleValue { speed = current }
  }

  /// The browse-tree podcast node of the loaded episode, or nil when nothing
  /// is loaded (or on any error).
  func nowPlayingPodcast(completion: @escaping ((id: String, title: String)?) -> Void) {
    guard let channel else { return completion(nil) }
    channel.invokeMethod("nowPlayingPodcast", arguments: nil) { reply in
      guard let map = reply as? [String: Any], let id = map["id"] as? String,
        let title = map["title"] as? String
      else { return completion(nil) }
      completion((id, title))
    }
  }

  /// Asks Dart to move to the next speed preset (the rule lives in Dart, the
  /// same as Android Auto's speed action); the new speed, or nil on failure.
  /// `playbackOptions` follows and refreshes `speed` and the button.
  func cycleSpeed(completion: @escaping (Double?) -> Void) {
    guard let channel else { return completion(nil) }
    channel.invokeMethod("cycleSpeed", arguments: nil) { reply in
      completion((reply as? NSNumber)?.doubleValue)
    }
  }

  /// Runs `work` once the channel exists.
  func whenReady(_ work: @escaping () -> Void) {
    if channel != nil { work() } else { waiting.append(work) }
  }

  /// The children of `parentId`; empty on any error (never throws).
  func children(of parentId: String, completion: @escaping ([CarPlayItem]) -> Void) {
    guard let channel else { return completion([]) }
    channel.invokeMethod("children", arguments: ["parentId": parentId]) { reply in
      let maps = reply as? [[String: Any]] ?? []
      completion(maps.compactMap(CarPlayItem.init))
    }
  }

  /// Asks Dart to play `id`; false when it did not start.
  func play(_ id: String, completion: @escaping (Bool) -> Void) {
    guard let channel else { return completion(false) }
    channel.invokeMethod("play", arguments: ["id": id]) { reply in
      completion(reply as? Bool ?? false)
    }
  }

  /// The artwork at `url`, scaled to `size` points, delivered on the main
  /// thread (at once when cached). Never blocks; a failed load never calls
  /// back, so the caller keeps its placeholder. With `path` (the app's cached
  /// thumbnail) the file is read from disk off the main thread and the network
  /// is not used; if it cannot be read, `url` is downloaded as usual.
  func image(
    at url: URL, path: String? = nil, size: CGSize, completion: @escaping (UIImage) -> Void
  ) {
    if let cached = images.object(forKey: url as NSURL) { return completion(cached) }
    if loading[url] != nil {
      loading[url]?.append(completion)
      return
    }
    loading[url] = [completion]
    guard let path else { return enqueueDownload(url, size: size) }
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let scaled = UIImage(contentsOfFile: path).map { CarPlayBridge.scaled($0, to: size) }
      DispatchQueue.main.async {
        guard let self else { return }
        guard let scaled else {
          // No network for a local key (an http cover known only by its file).
          if url.isFileURL { self.loading.removeValue(forKey: url); return }
          return self.enqueueDownload(url, size: size)
        }
        self.finish(url, with: scaled)
      }
    }
  }

  /// `path` when it is a readable file inside the app's container (Dart only
  /// sends cache files; anything else is ignored), else nil.
  static func containerFile(_ path: String) -> String? {
    let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"
    guard file.path.hasPrefix(home), FileManager.default.isReadableFile(atPath: file.path) else {
      return nil
    }
    return file.path
  }

  private func enqueueDownload(_ url: URL, size: CGSize) {
    queued.append((url, size))
    startDownloads()
  }

  /// Caches `image` for `url` and hands it to everyone waiting (main thread).
  private func finish(_ url: URL, with image: UIImage) {
    images.setObject(image, forKey: url as NSURL)
    (loading.removeValue(forKey: url) ?? []).forEach { $0(image) }
  }

  /// Starts queued downloads while fewer than `maxDownloads` run (main
  /// thread).
  private func startDownloads() {
    while running < CarPlayBridge.maxDownloads, !queued.isEmpty {
      let (url, size) = queued.removeLast()
      running += 1
      download(url, size: size, retry: true)
    }
  }

  /// One download; a dropped connection is retried once.
  private func download(_ url: URL, size: CGSize, retry: Bool) {
    URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
      if retry, (error as? URLError)?.code == .networkConnectionLost {
        DispatchQueue.main.async { self?.download(url, size: size, retry: false) }
        return
      }
      var scaled: UIImage?
      if let data, (response as? HTTPURLResponse)?.statusCode == 200,
        let image = UIImage(data: data)
      {
        scaled = CarPlayBridge.scaled(image, to: size)
      }
      DispatchQueue.main.async {
        guard let self else { return }
        self.running -= 1
        if let scaled {
          self.finish(url, with: scaled)
        } else {
          self.loading.removeValue(forKey: url)
        }
        self.startDownloads()
      }
    }.resume()
  }

  private static func scaled(_ image: UIImage, to size: CGSize) -> UIImage {
    UIGraphicsImageRenderer(size: size).image { _ in
      image.draw(in: aspectFill(image.size, in: size))
    }
  }

  private static func aspectFill(_ source: CGSize, in target: CGSize) -> CGRect {
    guard source.width > 0, source.height > 0 else { return CGRect(origin: .zero, size: target) }
    let scale = max(target.width / source.width, target.height / source.height)
    let size = CGSize(width: source.width * scale, height: source.height * scale)
    return CGRect(
      x: (target.width - size.width) / 2, y: (target.height - size.height) / 2,
      width: size.width, height: size.height)
  }
}
