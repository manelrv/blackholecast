import 'download.dart';
import 'podcast.dart';

/// Finds the local file of a downloaded episode (S6).
abstract interface class LocalEpisodeFiles {
  /// Absolute path of the downloaded file of the episode, or null when it is
  /// not downloaded. If the record says downloaded but the file is gone, the
  /// episode becomes "not downloaded" (its record is removed) and this
  /// returns null.
  Future<String?> localPath(Uri feedUrl, String guid);
}

/// Manual episode downloads: request, watch, cancel, retry and delete.
///
/// Keys are the feed URL (normalized, see `normalizeFeedUrl`) and the GUID.
/// Nothing here throws for an episode that is not known: the call does
/// nothing.
abstract interface class DownloadManager implements LocalEpisodeFiles {
  /// Starts the engine and reconciles the records with the downloader and
  /// with the files on disk: a downloaded record whose file is gone becomes
  /// "not downloaded", a file or transfer without a record is deleted, and an
  /// unfinished record whose transfer was lost starts again. Call it once at
  /// app start.
  Future<void> start();

  /// Every download (any state), newest request first; emits on listen and
  /// after every change. Progress changes arrive at most once per percent.
  Stream<List<EpisodeDownload>> watchAll();

  /// The downloads of one podcast by GUID; emits on listen and after every
  /// change. A missing GUID means "not downloaded".
  Stream<Map<String, EpisodeDownload>> watchPodcast(Uri feedUrl);

  /// Bytes used by downloaded episodes (not counting unfinished ones).
  Stream<int> watchTotalBytes();

  /// The download of one episode, null when not downloaded.
  Future<EpisodeDownload?> get(Uri feedUrl, String guid);

  /// Requests the download of [episode]. Does nothing when it is already
  /// queued, downloading, waiting or downloaded; a failed one starts again.
  /// With "Download using mobile data" off it waits for Wi-Fi (S5).
  Future<void> enqueue(Podcast podcast, Episode episode);

  /// Stops a pending transfer and forgets it (back to "not downloaded"),
  /// deleting what was received. A finished or failed download is not
  /// affected: use [delete].
  Future<void> cancel(Uri feedUrl, String guid);

  /// Starts a failed download again, from the stored episode. It stays
  /// failed when the episode left the feed. Other states: nothing.
  Future<void> retry(Uri feedUrl, String guid);

  /// Removes the download in any state, with its file.
  Future<void> delete(Uri feedUrl, String guid);

  /// Removes every download of one podcast (unsubscribing).
  Future<void> deletePodcast(Uri feedUrl);

  /// Removes every download.
  Future<void> deleteAll();

  /// Deletes the downloads that "Delete downloads after listening" asks to
  /// delete: completed ones whose episode was marked played after the
  /// download completed, while the switch is on, except the episode the
  /// player holds (loaded or loading). Runs one at a time; triggers during a
  /// run schedule exactly one more. Does nothing when nothing qualifies.
  Future<void> sweepPlayedDownloads();

  Future<void> dispose();
}
