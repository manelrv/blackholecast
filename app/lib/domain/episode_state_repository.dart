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
    this.archived = false,
  });

  /// Saved listening position; zero when unplayed or finished.
  final Duration position;
  final bool played;

  /// When the episode was marked played, in UTC.
  final DateTime? playedAt;

  /// Hidden by the listener (S24): out of the podcast's list, never
  /// auto-downloaded, never chosen to continue with the podcast. Position and
  /// played are independent of it.
  final bool archived;

  @override
  bool operator ==(Object other) =>
      other is EpisodeState &&
      other.position == position &&
      other.played == played &&
      other.playedAt == playedAt &&
      other.archived == archived;

  @override
  int get hashCode => Object.hash(position, played, playedAt, archived);

  @override
  String toString() =>
      'EpisodeState(position: $position, played: $played, '
      'playedAt: $playedAt, archived: $archived)';
}

/// A started episode: position above zero, not played, not archived.
class StartedEpisode {
  const StartedEpisode(this.ref, this.position, {this.updatedAt});

  final EpisodeRef ref;
  final Duration position;

  /// When the state last changed (what orders the list); null when the
  /// source does not know.
  final DateTime? updatedAt;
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

  /// The states of every touched or archived episode of every feed (archived
  /// included, see [EpisodeState.archived]); emits the current map first, then
  /// again after each write. For evaluating smart lists.
  Stream<Map<EpisodeRef, EpisodeState>> watchAll();

  /// Stores [position] (negative values count as zero). Does not change the
  /// played flag.
  Future<void> savePosition(Uri feedUrl, String guid, Duration position);

  /// Marks the episode played: position back to zero, `playedAt` set to now.
  Future<void> markPlayed(Uri feedUrl, String guid);

  /// Marks the episode unplayed: played flag and `playedAt` cleared, position
  /// zero (so it reads as unplayed, not started). Emits no played event.
  Future<void> markUnplayed(Uri feedUrl, String guid);

  /// [markPlayed] for each of [guids] of one feed, in transactions of at most
  /// 500 episodes: the same state, sync records and played events as one call
  /// each, without a transaction per episode. An episode already played is
  /// left as it is (its `playedAt` and sync stamp do not move).
  ///
  /// With [onlyUntouched], an episode that has any stored state (played flag,
  /// position or `playedAt`) is left exactly as it is; only episodes with none
  /// are marked.
  Future<void> markPlayedMany(
    Uri feedUrl,
    Iterable<String> guids, {
    bool onlyUntouched = false,
  });

  /// [markUnplayed] for each of [guids] of one feed, batched like
  /// [markPlayedMany]. Every listed episode is written, so its position is
  /// cleared too.
  Future<void> markUnplayedMany(Uri feedUrl, Iterable<String> guids);

  /// Writes [previous]'s played flag, `playedAt` and position exactly, as one
  /// new change (to undo a bulk mark). Archived is untouched. Emits no played
  /// event.
  ///
  /// With [onlyIfAbsent], nothing is written (and nothing queued for sync)
  /// when the episode has any stored state row, even one with default values
  /// (an explicit mark unplayed); the check and the write are one atomic step.
  Future<void> restoreState(
    Uri feedUrl,
    String guid,
    EpisodeState previous, {
    bool onlyIfAbsent = false,
  });

  /// Hides the episode (S24). Position, played flag, queue and downloads are
  /// untouched. Archiving an archived episode changes nothing.
  Future<void> archive(Uri feedUrl, String guid);

  /// Shows an archived episode again. Changes nothing for an episode that is
  /// not archived.
  Future<void> unarchive(Uri feedUrl, String guid);

  /// The started episodes (position above zero, not played, not archived) of
  /// the subscribed podcasts that still have the episode stored, the most
  /// recently changed state first, at most ten (the
  /// library row never shows more); emits the current list first, then again
  /// after each write.
  Stream<List<StartedEpisode>> watchStarted();
}
