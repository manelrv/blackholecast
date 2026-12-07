import Foundation

// What the widgets read: the values the app publishes through home_widget
// into the App Group's UserDefaults (lib/data/widget/widget_publisher.dart,
// `WidgetKeys`). Only what the widget shows is stored: no feed, enclosure or
// image URL and no token.

enum WidgetKeys {
  static let appGroup = "group.com.blackholecast.app"
  static let kind = "BlackholeCastPlayer"

  static let hasEpisode = "has_episode"
  static let title = "title"
  static let podcast = "podcast"
  static let playing = "playing"
  static let positionMs = "position_ms"
  static let durationMs = "duration_ms"
  static let nextTitle = "next_title"
  static let skipForwardSeconds = "skip_forward_s"
  static let artworkPath = "artwork_path"
  static let publishedAtMs = "published_at_ms"

  static let labelNothingPlaying = "label_nothing_playing"
  static let labelOpenApp = "label_open_app"
  static let labelUpNext = "label_up_next"
  static let labelPlaying = "label_playing"
  static let labelPaused = "label_paused"
  static let labelPlay = "label_play"
  static let labelPause = "label_pause"
  static let labelSkipForward = "label_skip_forward"
  static let labelElapsed = "label_elapsed"
  static let labelRemaining = "label_remaining"
}

/// The widget's words, in the app's language (taken from the app's ARB files
/// by the Dart publisher). Before the app has published once, only the two
/// words of the empty state exist, from this extension's own
/// Localizable.strings, which the widget gallery needs anyway.
struct WidgetLabels: Equatable {
  var nothingPlaying: String
  var openApp: String
  var upNext: String
  var playing: String
  var paused: String
  var play: String
  var pause: String
  var skipForward: String
  var elapsed: String
  /// A template: `{time}` is replaced by the formatted time.
  var remaining: String

  static func read(_ d: UserDefaults?) -> WidgetLabels {
    func text(_ key: String, fallback: String = "") -> String {
      (d?.string(forKey: key)).flatMap { $0.isEmpty ? nil : $0 } ?? fallback
    }
    return WidgetLabels(
      nothingPlaying: text(
        WidgetKeys.labelNothingPlaying,
        fallback: String(localized: "widget.nothingPlaying")),
      openApp: text(
        WidgetKeys.labelOpenApp, fallback: String(localized: "widget.openApp")),
      upNext: text(WidgetKeys.labelUpNext),
      playing: text(WidgetKeys.labelPlaying),
      paused: text(WidgetKeys.labelPaused),
      play: text(WidgetKeys.labelPlay),
      pause: text(WidgetKeys.labelPause),
      skipForward: text(WidgetKeys.labelSkipForward),
      elapsed: text(WidgetKeys.labelElapsed),
      remaining: text(WidgetKeys.labelRemaining, fallback: "{time}"))
  }
}

/// The player as the widget draws it at one moment.
struct PlayerSnapshot: Equatable {
  var hasEpisode: Bool
  var title: String
  var podcast: String
  var playing: Bool
  var position: TimeInterval
  var duration: TimeInterval?
  var nextTitle: String?
  var skipSeconds: Int
  var artworkPath: String?
  var publishedAt: Date
  var labels: WidgetLabels

  /// A playing state older than this is drawn as paused: the app publishes
  /// every 15 s while it plays, so a silence means it is gone (the same rule
  /// as the Android widget, with some room for WidgetKit's own delays).
  static let freshness: TimeInterval = 45

  var progress: Double? {
    guard let duration, duration > 0 else { return nil }
    return min(max(position / duration, 0), 1)
  }

  var remaining: TimeInterval? {
    guard let duration else { return nil }
    return max(duration - position, 0)
  }

  /// The snapshot as it will look at [date]: a playing episode moves on with
  /// the clock while the data is fresh, and turns paused when it is not.
  func at(_ date: Date) -> PlayerSnapshot {
    guard hasEpisode, playing else { return self }
    // Never beyond the freshness limit: once the state is stale the ring
    // stops where it last was shown, it does not jump back to the stored
    // position.
    let age = min(date.timeIntervalSince(publishedAt), Self.freshness)
    var s = self
    if date.timeIntervalSince(publishedAt) > Self.freshness { s.playing = false }
    if age > 0 {
      let moved = position + age
      s.position = duration.map { min(moved, $0) } ?? moved
    }
    return s
  }

  static func load() -> PlayerSnapshot {
    let d = UserDefaults(suiteName: WidgetKeys.appGroup)
    let labels = WidgetLabels.read(d)
    func number(_ key: String) -> Double? { (d?.object(forKey: key) as? NSNumber)?.doubleValue }
    let has = d?.bool(forKey: WidgetKeys.hasEpisode) ?? false
    let published = number(WidgetKeys.publishedAtMs).map {
      Date(timeIntervalSince1970: $0 / 1000)
    } ?? .distantPast
    let artwork = d?.string(forKey: WidgetKeys.artworkPath)
    return PlayerSnapshot(
      hasEpisode: has,
      title: d?.string(forKey: WidgetKeys.title) ?? "",
      podcast: d?.string(forKey: WidgetKeys.podcast) ?? "",
      playing: has && (d?.bool(forKey: WidgetKeys.playing) ?? false),
      position: (number(WidgetKeys.positionMs) ?? 0) / 1000,
      duration: number(WidgetKeys.durationMs).map { $0 / 1000 },
      nextTitle: d?.string(forKey: WidgetKeys.nextTitle),
      skipSeconds: Int(number(WidgetKeys.skipForwardSeconds) ?? 30),
      artworkPath: has ? artwork : nil,
      publishedAt: published,
      labels: labels)
  }

  /// What the widget gallery shows: a sample drawn redacted (the strings are
  /// never legible, so none is user-facing).
  static let sample = PlayerSnapshot(
    hasEpisode: true, title: "Episode title", podcast: "Podcast", playing: true,
    position: 1860, duration: 3000, nextTitle: "Next episode", skipSeconds: 30,
    artworkPath: nil, publishedAt: .now,
    labels: WidgetLabels(
      nothingPlaying: "", openApp: "", upNext: "Up next", playing: "Playing",
      paused: "Paused", play: "", pause: "", skipForward: "", elapsed: "elapsed",
      remaining: "{time}"))

  static var empty: PlayerSnapshot {
    PlayerSnapshot(
      hasEpisode: false, title: "", podcast: "", playing: false, position: 0,
      duration: nil, nextTitle: nil, skipSeconds: 30, artworkPath: nil,
      publishedAt: .distantPast, labels: WidgetLabels.read(nil))
  }
}
