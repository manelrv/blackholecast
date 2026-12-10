/// The remembered list controls of the podcast screen and History (ux-review
/// T4e) and the shell's sidebar state: one global choice per screen, kept on the device (never synced).
///
/// Pure Dart: the stored preference lives behind
/// `screenPreferencesRepositoryProvider`.
library;

import 'episode_list.dart';

/// The remembered choices of the podcast screen and History.
class ScreenPreferences {
  const ScreenPreferences({
    this.podcastFilter = EpisodeFilter.unplayed,
    this.podcastShowArchived = false,
    this.historyFeed,
    this.sidebarCollapsed = false,
  });

  /// The podcast screen's tab, for every podcast.
  final EpisodeFilter podcastFilter;

  /// The podcast screen's "Show archived".
  final bool podcastShowArchived;

  /// The normalized feed URL of History's podcast filter; null shows all.
  final String? historyFeed;

  /// The shell's sidebar folded to the rail by the listener (adaptive shell,
  /// expanded and large windows; narrower windows always show the rail).
  final bool sidebarCollapsed;

  ScreenPreferences copyWith({
    EpisodeFilter? podcastFilter,
    bool? podcastShowArchived,
    String? historyFeed,
    bool clearHistoryFeed = false,
    bool? sidebarCollapsed,
  }) => ScreenPreferences(
    podcastFilter: podcastFilter ?? this.podcastFilter,
    podcastShowArchived: podcastShowArchived ?? this.podcastShowArchived,
    historyFeed: clearHistoryFeed ? null : historyFeed ?? this.historyFeed,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
  );

  @override
  bool operator ==(Object other) =>
      other is ScreenPreferences &&
      other.podcastFilter == podcastFilter &&
      other.podcastShowArchived == podcastShowArchived &&
      other.historyFeed == historyFeed &&
      other.sidebarCollapsed == sidebarCollapsed;

  @override
  int get hashCode => Object.hash(
    podcastFilter,
    podcastShowArchived,
    historyFeed,
    sidebarCollapsed,
  );

  /// The stored name of a filter; null or unknown reads as Unplayed.
  static EpisodeFilter parseFilter(String? value) {
    for (final f in EpisodeFilter.values) {
      if (f.name == value) return f;
    }
    return EpisodeFilter.unplayed;
  }
}

/// Where the choices are kept.
abstract interface class ScreenPreferencesRepository {
  /// The choices now (what [watch] emits first).
  ScreenPreferences get current;

  /// The choices; emits on listen and after every change.
  Stream<ScreenPreferences> watch();

  Future<void> setPodcastFilter(EpisodeFilter filter);

  Future<void> setPodcastShowArchived(bool on);

  /// Sets History's podcast filter; null shows every podcast.
  Future<void> setHistoryFeed(String? feed);

  /// Sets whether the shell's sidebar is folded to the rail.
  Future<void> setSidebarCollapsed(bool collapsed);
}
