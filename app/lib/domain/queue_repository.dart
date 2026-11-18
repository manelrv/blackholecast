/// The Up Next queue (S9): episodes that play after the current one.
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

import 'podcast.dart';
import 'podcast_repository.dart';

/// One queued episode with the data the UI and the player need.
///
/// [podcast] carries the podcast fields only (its `episodes` list is empty).
class QueueEntry {
  const QueueEntry({required this.podcast, required this.episode});

  final Podcast podcast;
  final Episode episode;

  /// Whether this entry is [episode] of [podcast] (feed URLs compared by
  /// [normalizeFeedUrl]).
  bool isFor(Podcast podcast, Episode episode) =>
      this.episode.guid == episode.guid &&
      normalizeFeedUrl(this.podcast.feedUrl) ==
          normalizeFeedUrl(podcast.feedUrl);
}

/// The ordered list of episodes that play after the current one. The current
/// episode is not in it, and an episode appears at most once: adding one that
/// is already queued moves it.
///
/// Episodes are identified by feed URL (see [normalizeFeedUrl]) and GUID. An
/// episode that is not stored on the device cannot be queued: it is ignored.
/// Every change that alters the queue is stamped (`updated_at`, `device_id`)
/// for last-writer-wins sync; a call that changes nothing is not.
abstract interface class QueueRepository {
  /// The queue in play order, now and after every change.
  Stream<List<QueueEntry>> watch();

  /// Puts [episode] first in the queue.
  Future<void> playNext(Podcast podcast, Episode episode);

  /// Puts [episode] last in the queue.
  Future<void> addLast(Podcast podcast, Episode episode);

  /// Moves the entry at [oldIndex] so that it sits at [newIndex] in the
  /// resulting list. Throws [RangeError] (changing nothing) when either index
  /// is outside the queue.
  Future<void> move(int oldIndex, int newIndex);

  /// Removes [episode] from the queue; one that is not queued is ignored.
  Future<void> remove(Podcast podcast, Episode episode);

  /// Empties the queue.
  Future<void> clear();

  /// Removes and returns the first entry; null when the queue is empty.
  Future<QueueEntry?> takeFirst();
}
