/// Listening state of episodes, kept on the device.
library;

import 'dart:async';

import 'podcast_repository.dart' show normalizeFeedUrl;

/// Where the listener left an episode.
class EpisodeState {
  const EpisodeState({
    this.position = Duration.zero,
    this.played = false,
    this.playedAt,
  });

  /// Saved listening position; zero when unplayed or finished.
  final Duration position;
  final bool played;

  /// When the episode was marked played, in UTC.
  final DateTime? playedAt;

  @override
  bool operator ==(Object other) =>
      other is EpisodeState &&
      other.position == position &&
      other.played == played &&
      other.playedAt == playedAt;

  @override
  int get hashCode => Object.hash(position, played, playedAt);

  @override
  String toString() =>
      'EpisodeState(position: $position, played: $played, playedAt: $playedAt)';
}

/// An episode, by normalized feed URL (see `normalizeFeedUrl`) and GUID.
class EpisodeRef {
  EpisodeRef(Uri feedUrl, this.guid) : feedUrl = normalizeFeedUrl(feedUrl);

  final Uri feedUrl;
  final String guid;

  @override
  bool operator ==(Object other) =>
      other is EpisodeRef && other.feedUrl == feedUrl && other.guid == guid;

  @override
  int get hashCode => Object.hash(feedUrl, guid);

  @override
  String toString() => 'EpisodeRef($feedUrl, $guid)';
}

/// Per-episode state, keyed by feed URL (see `normalizeFeedUrl`) and GUID.
abstract interface class EpisodeStateRepository {
  /// One event each time an episode changes from unplayed (or never touched)
  /// to played, after the state is stored: the natural end of an episode or a
  /// manual mark. Marking an already played episode emits nothing. Not
  /// replayed to late listeners, and not emitted for [savePosition].
  Stream<EpisodeRef> get playedEvents;

  /// The saved state; a default [EpisodeState] for an episode never touched.
  Future<EpisodeState> get(Uri feedUrl, String guid);

  /// The states of every touched episode of one feed, by GUID; emits the
  /// current map first, then again after each write to that feed.
  Stream<Map<String, EpisodeState>> watchPodcast(Uri feedUrl);

  /// Stores [position] (negative values count as zero). Does not change the
  /// played flag.
  Future<void> savePosition(Uri feedUrl, String guid, Duration position);

  /// Marks the episode played: position back to zero, `playedAt` set to now.
  Future<void> markPlayed(Uri feedUrl, String guid);
}
