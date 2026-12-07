import SwiftUI
import WidgetKit

struct PlayerEntry: TimelineEntry {
  let date: Date
  let snapshot: PlayerSnapshot
  var isPreview = false
}

struct PlayerProvider: TimelineProvider {
  func placeholder(in context: Context) -> PlayerEntry {
    PlayerEntry(date: .now, snapshot: .sample, isPreview: true)
  }

  func getSnapshot(in context: Context, completion: @escaping (PlayerEntry) -> Void) {
    if context.isPreview {
      completion(PlayerEntry(date: .now, snapshot: .sample, isPreview: true))
    } else {
      let now = Date()
      completion(PlayerEntry(date: now, snapshot: PlayerSnapshot.entries(for: .load(), now: now)[0].snapshot))
    }
  }

  /// The published state. While it plays the elapsed and remaining times are
  /// time-based views (`playbackRange`) that move by themselves with no reload
  /// at all; the ring and the satellite are drawn, so the timeline places them
  /// with an entry every 15 s up to the freshness limit and a last entry draws
  /// the state as paused once it is stale (the app is gone). The app reloads
  /// on every play, pause, seek and load, and every 2 min while playing.
  func getTimeline(in context: Context, completion: @escaping (Timeline<PlayerEntry>) -> Void) {
    let stored = PlayerSnapshot.load()
    let now = Date()
    let entries = PlayerSnapshot.entries(for: stored, now: now).map {
      PlayerEntry(date: $0.date, snapshot: $0.snapshot)
    }
    completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
  }
}

struct PlayerWidgetView: View {
  @Environment(\.widgetFamily) private var family
  var entry: PlayerEntry

  var body: some View {
    content
      .redacted(reason: entry.isPreview ? .placeholder : [])
      .widgetURL(playerURL)
      .widgetBackground(WidgetBackground())
  }

  @ViewBuilder private var content: some View {
    switch family {
    case .systemSmall: SmallView(snapshot: entry.snapshot)
    case .systemMedium: MediumView(snapshot: entry.snapshot)
    case .systemLarge: LargeView(snapshot: entry.snapshot)
    case .accessoryCircular: CircularAccessoryView(snapshot: entry.snapshot)
    case .accessoryRectangular: RectangularAccessoryView(snapshot: entry.snapshot)
    case .accessoryInline: InlineAccessoryView(snapshot: entry.snapshot)
    default: MediumView(snapshot: entry.snapshot)
    }
  }
}

extension View {
  /// iOS 17 draws the background as the widget's container; before that it is
  /// an ordinary background.
  @ViewBuilder func widgetBackground<B: View>(_ background: B) -> some View {
    if #available(iOS 17.0, *) {
      containerBackground(for: .widget) { background }
    } else {
      self.background(background)
    }
  }
}

private let families: [WidgetFamily] = [
  .systemSmall, .systemMedium, .systemLarge,
  .accessoryCircular, .accessoryRectangular, .accessoryInline,
]

/// iOS 17 adds content margins that the layout does not want (it draws edge
/// to edge, as iOS 16 does).
@available(iOS 17.0, *)
struct BlackholeCastWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetKeys.kind, provider: PlayerProvider()) { entry in
      PlayerWidgetView(entry: entry)
    }
    .configurationDisplayName("widget.displayName")
    .description("widget.description")
    .supportedFamilies(families)
    .contentMarginsDisabled()
  }
}

struct BlackholeCastWidgetCompat: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetKeys.kind, provider: PlayerProvider()) { entry in
      PlayerWidgetView(entry: entry)
    }
    .configurationDisplayName("widget.displayName")
    .description("widget.description")
    .supportedFamilies(families)
  }
}

@available(iOS 17.0, *)
struct BlackholeCastWidgetsBundle: WidgetBundle {
  var body: some Widget { BlackholeCastWidget() }
}

struct BlackholeCastWidgetsCompatBundle: WidgetBundle {
  var body: some Widget { BlackholeCastWidgetCompat() }
}

/// One widget either way: the bundle depends on the iOS version only because
/// `contentMarginsDisabled()` exists from iOS 17 and a widget bundle cannot
/// branch on availability.
@main
struct BlackholeCastWidgetsMain {
  static func main() {
    if #available(iOS 17.0, *) {
      BlackholeCastWidgetsBundle.main()
    } else {
      BlackholeCastWidgetsCompatBundle.main()
    }
  }
}
