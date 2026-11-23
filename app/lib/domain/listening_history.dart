/// Listening history (product spec S2, S3): the episodes the user listened to,
/// across all podcasts, newest listen first. Synced between devices.
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

import 'podcast.dart';

/// Seconds of actual playback in one load after which an episode counts as
/// listened to.
const historyListenThreshold = Duration(seconds: 30);

/// One episode in the history: the time of its last listen plus a snapshot of
/// what the listener saw, so the entry stays meaningful when the feed drops the
/// episode, after unsubscribing, and on a device that never stored the episode.
class HistoryEntry {
  const HistoryEntry({
    required this.feedUrl,
    required this.guid,
    required this.listenedAt,
    required this.episodeTitle,
    required this.podcastTitle,
    required this.enclosureUrl,
    this.imageUrl,
    this.duration,
    this.publishedAt,
    this.storedPodcast,
    this.storedEpisode,
  });

  /// Normalized feed URL; with [guid], the key of the entry.
  final Uri feedUrl;
  final String guid;

  /// When the episode was last listened to, UTC.
  final DateTime listenedAt;
  final String episodeTitle;
  final String podcastTitle;
  final Uri enclosureUrl;

  /// The episode image, else the podcast cover; null when there is none.
  final Uri? imageUrl;
  final Duration? duration;
  final DateTime? publishedAt;

  /// The podcast (without its episodes) and the episode as this device stores
  /// them now, when the podcast is subscribed and still lists the episode.
  final Podcast? storedPodcast;
  final Episode? storedEpisode;

  /// What to give the player: the stored episode when there is one, else one
  /// rebuilt from the snapshot (played from its enclosure URL).
  Podcast get podcast =>
      storedPodcast ??
      Podcast(feedUrl: feedUrl, title: podcastTitle, imageUrl: imageUrl);

  Episode get episode =>
      storedEpisode ??
      Episode(
        guid: guid,
        title: episodeTitle,
        enclosure: Enclosure(url: enclosureUrl),
        imageUrl: imageUrl,
        publishedAt: publishedAt,
        duration: duration,
      );
}

/// The listening history of this installation, merged with the other devices
/// of the account by sync. Entries are identified by feed URL (see
/// `normalizeFeedUrl`) and GUID: one per episode.
///
/// Recording, removing and clearing never touch an episode's position, played
/// state or downloads.
abstract interface class HistoryRepository {
  /// The entries that were not removed, last listen first; emits on listen and
  /// after every change.
  Stream<List<HistoryEntry>> watch();

  /// Records a listen of [episode] now: creates the entry from a snapshot of
  /// [podcast] and [episode] (the length is [duration] when the episode has
  /// none), or moves an existing one (also a removed one) to now and
  /// refreshes its snapshot.
  Future<void> record(Podcast podcast, Episode episode, {Duration? duration});

  /// Removes one entry (a tombstone, so the removal syncs); an unknown or
  /// already removed entry is ignored.
  Future<void> remove(Uri feedUrl, String guid);

  /// Removes every entry this device holds; returns how many.
  Future<int> clear();
}
