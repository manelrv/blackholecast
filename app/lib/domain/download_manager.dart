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
  /// unfinished record with no live engine task becomes failed as interrupted
  /// (nothing restarts by itself; the user retries). Call it once at app
  /// start.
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
  /// queued, downloading, paused or downloaded; a failed one starts again.
  /// With "Download using mobile data" off the transfer only runs on Wi-Fi
  /// (S5); the policy is fixed for this attempt. The episode's stored row is
  /// written with the request when it is missing (a refresh may have dropped
  /// it since the caller's snapshot), so a downloaded episode always plays.
  Future<void> enqueue(Podcast podcast, Episode episode);

  /// Stops a pending transfer and forgets it (back to "not downloaded"),
  /// deleting what was received. A finished or failed download is not
  /// affected: use [delete].
  Future<void> cancel(Uri feedUrl, String guid);

  /// Starts a failed download again as a fresh attempt, from the stored
  /// episode, with the current "Download using mobile data" setting. It stays
  /// failed when the episode is not stored. Other states: nothing.
  Future<void> retry(Uri feedUrl, String guid);

  /// Gives a queued or paused download that was requested Wi-Fi only a fresh
  /// attempt that may use mobile data: the waiting attempt is cancelled and
  /// the episode requested again, for this download only (the global "Download
  /// using mobile data" setting is not changed). Running, finished, failed
  /// and unknown downloads, and ones whose episode is not stored, are left
  /// as they are.
  Future<void> downloadOverMobile(Uri feedUrl, String guid);

  /// Removes the download in any state, with its file.
  Future<void> delete(Uri feedUrl, String guid);

  /// Removes every download of one podcast (unsubscribing).
  Future<void> deletePodcast(Uri feedUrl);

  /// Removes every download.
  Future<void> deleteAll();

  Future<void> dispose();
}
