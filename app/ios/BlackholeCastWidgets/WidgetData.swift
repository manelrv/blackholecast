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
  /// A live radio station is loaded (D52): play and pause only.
  static let live = "live"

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
  /// Where the episode's timeline starts (`published_at - position` of the
  /// publication). Entries projected from one publication keep it, so every
  /// entry's timer ends at the same date even when the position is clamped at
  /// the end of the episode. Nil: derived from `publishedAt` and `position`.
  var start: Date? = nil
  /// A live station: no skip forward, no elapsed or remaining time.
  var live: Bool = false

  /// A playing state older than this is drawn as paused. The app saves the
  /// position every 15 s while it plays and reloads the widget at least every
  /// 2 min (progress itself needs no reload: see [playbackRange]), so a longer
  /// silence means the app is gone.
  static let freshness: TimeInterval = 150

  var progress: Double? {
    guard let duration, duration > 0 else { return nil }
    return min(max(position / duration, 0), 1)
  }

  var remaining: TimeInterval? {
    guard let duration else { return nil }
    return max(duration - position, 0)
  }

  /// While playing: the span of dates over which the episode plays, anchored
  /// so that `publishedAt` is at `position`. The views draw the ring, the
  /// elapsed and the remaining time from it with SwiftUI's time-based views
  /// (`ProgressView(timerInterval:)`, `Text(timerInterval:)`), which the
  /// system keeps moving without any reload or timeline entry. Nil when
  /// paused, empty or without a duration.
  var playbackRange: ClosedRange<Date>? {
    guard hasEpisode, playing, let duration, duration > 0 else { return nil }
    let start = start ?? publishedAt.addingTimeInterval(-position)
    return start...start.addingTimeInterval(duration)
  }

  /// The same state drawn as paused where it stopped being believed: the
  /// position moves on to the freshness limit and no further (it never jumps
  /// back to the stored one).
  var stale: PlayerSnapshot {
    var s = self
    s.playing = false
    let moved = position + Self.freshness
    s.position = duration.map { min(moved, $0) } ?? moved
    return s
  }

  /// The same playing state moved on to [date] (the anchor of
  /// [playbackRange] does not change).
  func projected(to date: Date) -> PlayerSnapshot {
    var s = self
    s.start = start ?? publishedAt.addingTimeInterval(-position)
    let moved = position + max(date.timeIntervalSince(publishedAt), 0)
    s.position = duration.map { min(moved, $0) } ?? moved
    s.publishedAt = date
    return s
  }

  /// Seconds between the entries of a playing timeline: they place the ring
  /// and the satellite; the times are time-based views and move by
  /// themselves.
  static let entryInterval: TimeInterval = 15

  /// The entries of the timeline at [now]. A playing state that is fresh gets
  /// an entry every [entryInterval] up to the freshness limit, and the stale
  /// look right after it; anything else is a single static entry.
  static func entries(for stored: PlayerSnapshot, now: Date) -> [(date: Date, snapshot: PlayerSnapshot)] {
    guard stored.hasEpisode, stored.playing else { return [(now, stored)] }
    let limit = stored.publishedAt.addingTimeInterval(freshness)
    if now >= limit { return [(now, stored.stale)] }
    var out = [(date: Date, snapshot: PlayerSnapshot)]()
    var date = now
    while date < limit {
      out.append((date, stored.projected(to: date)))
      date = date.addingTimeInterval(entryInterval)
    }
    out.append((limit.addingTimeInterval(1), stored.stale))
    return out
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
      labels: labels,
      live: has && (d?.bool(forKey: WidgetKeys.live) ?? false))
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
