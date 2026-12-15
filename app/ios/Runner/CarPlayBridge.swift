import Flutter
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
  /// 0.0 to 1.0.
  let completion: Double?

  init?(_ map: [String: Any]) {
    guard let id = map["id"] as? String, let title = map["title"] as? String else { return nil }
    self.id = id
    self.title = title
    subtitle = map["subtitle"] as? String
    playable = map["playable"] as? Bool ?? false
    artUri = (map["artUri"] as? String).flatMap(URL.init(string:)).flatMap {
      $0.scheme == "https" ? $0 : nil
    }
    completion = (map["completion"] as? NSNumber)?.doubleValue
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

  private var channel: FlutterMethodChannel?
  private var waiting: [() -> Void] = []
  private let images = NSCache<NSURL, UIImage>()
  private var loading: [URL: [(UIImage) -> Void]] = [:]
  /// Artwork downloads waiting for a free slot. A list asks for all its
  /// covers at once; dozens of parallel requests to one CDN (iVoox) made it
  /// drop the connection (NSURLErrorNetworkConnectionLost) and lose them all.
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
  /// back, so the caller keeps its placeholder.
  func image(at url: URL, size: CGSize, completion: @escaping (UIImage) -> Void) {
    if let cached = images.object(forKey: url as NSURL) { return completion(cached) }
    if loading[url] != nil {
      loading[url]?.append(completion)
      return
    }
    loading[url] = [completion]
    queued.append((url, size))
    startDownloads()
  }

  /// Starts queued downloads while fewer than `maxDownloads` run (main
  /// thread).
  private func startDownloads() {
    while running < CarPlayBridge.maxDownloads, !queued.isEmpty {
      let (url, size) = queued.removeFirst()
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
        scaled = UIGraphicsImageRenderer(size: size).image { _ in
          image.draw(in: CarPlayBridge.aspectFill(image.size, in: size))
        }
      }
      DispatchQueue.main.async {
        guard let self else { return }
        self.running -= 1
        let callbacks = self.loading.removeValue(forKey: url) ?? []
        if let scaled {
          self.images.setObject(scaled, forKey: url as NSURL)
          callbacks.forEach { $0(scaled) }
        }
        self.startDownloads()
      }
    }.resume()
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
