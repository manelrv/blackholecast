import 'download.dart';
import 'episode_companions.dart';
import 'episode_state_repository.dart' show EpisodeRef;
import 'podcast.dart';

/// Why an automatic service wants a download deleted. Each is a rule the
/// manager evaluates itself, against the data it reads when it decides.
enum DeletionReason {
  /// The download is automatic and is among the automatic downloads of its
  /// podcast beyond the CURRENT keep limit (oldest published first).
  keepLimit,

  /// The download was made for a smart list (S5 of the smart lists feature),
  /// is still automatic, is no longer in the top `keep` of any auto-download
  /// list and its podcast's own rule does not keep it either.
  listCleanup,

  /// "Delete downloads after listening" is on now and the episode is played.
  afterListening,
}

/// What an automatic enqueue needs to still hold when the manager writes it.
class AutoEnqueueGuard {
  const AutoEnqueueGuard({required this.generation, required this.isForeground})
    : smartListId = null,
      picks = null;

  /// A request made for the smart list [smartListId]: instead of a podcast
  /// setting, the list must still have auto-download on and the episode must
  /// be one of [picks], the picks the caller's pass evaluated once for all its
  /// requests.
  const AutoEnqueueGuard.smartList({
    required String this.smartListId,
    required Set<EpisodeRef> this.picks,
    required this.isForeground,
  }) : generation = -1;

  /// The generation of the podcast's auto-download setting the caller saw
  /// (unused for a smart list request).
  final int generation;

  /// The smart list the request is made for; null for a podcast's own rule.
  final String? smartListId;

  /// The episodes the list wants downloaded (smart list requests only).
  final Set<EpisodeRef>? picks;

  /// Read synchronously inside the transaction that accepts the request.
  final bool Function() isForeground;
}

/// Finds the local file of a downloaded episode (S6).
abstract interface class LocalEpisodeFiles {
  /// Absolute path of the downloaded file of the episode, or null when it is
  /// not downloaded. If the record says downloaded but the file is gone, the
  /// episode becomes "not downloaded" (its record is removed) and this
  /// returns null.
  Future<String?> localPath(Uri feedUrl, String guid);

  /// The player holds this episode (call it before [localPath]): its download
  /// is not deleted automatically while pinned (see
  /// [DownloadManager.deleteAutomatically]). Deleting by the user is not
  /// affected. False when the pin is refused: only a file of My files that is
  /// being deleted right now (the player then goes on without it, and must not
  /// [unpin] what it does not hold); downloads always grant it.
  bool pin(Uri feedUrl, String guid);

  /// Releases the episode; automatic deletions that waited for it run again.
  void unpin(Uri feedUrl, String guid);
}

/// Manual episode downloads: request, watch, cancel, retry and delete.
///
/// Keys are the feed URL (normalized, see `normalizeFeedUrl`) and the GUID.
/// Nothing here throws for an episode that is not known: the call does
/// nothing.
abstract interface class DownloadManager
    implements LocalEpisodeFiles, EpisodeCompanionStore {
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
  ///
  /// With [auto] (the auto-downloader, S11) the request is automatic and
  /// always Wi-Fi only, and it is decided here, in one database transaction
  /// in the manager's queue: it does nothing when ANY download row exists for
  /// the episode (even a failed one) or the podcast is not subscribed. With
  /// a [guard] it also needs auto-download to be on in the same generation,
  /// the episode unplayed and not decided yet, and the app in the foreground
  /// (read synchronously at the end of those reads); then the download row
  /// and the episode's decision row are written together, so an accepted
  /// request is decided whatever happens to it later. The engine request
  /// follows the commit.
  ///
  /// With [temporary] (the automatic transcription queue) the download is
  /// marked as made only to transcribe the episode, when this call creates it
  /// (an episode that is already downloaded or downloading is not marked).
  /// Any later request without [temporary] for the same episode (the user
  /// asking for it) removes the mark. The mark is in memory: after a restart
  /// the download is a normal one and is never deleted for this reason.
  Future<void> enqueue(
    Podcast podcast,
    Episode episode, {
    bool auto = false,
    bool temporary = false,
    AutoEnqueueGuard? guard,
  });

  /// Deletes the download of the episode only while it is still marked
  /// temporary (see [enqueue]), without remembering a deletion by the user.
  /// Returns whether it was deleted; false (nothing changes) when it is not
  /// marked, because the user asked for it too or it is not ours.
  Future<bool> deleteTemporary(Uri feedUrl, String guid);

  /// Deletes the download of an episode for the declared [reason]; the manager
  /// decides in ONE transaction that reads the current row, settings and
  /// episode data: the row must still be the attempt [attemptId] and the
  /// reason must hold on what it reads then (see [DeletionReason]). As the
  /// last synchronous step before the DELETE it checks the player's pin: a
  /// pinned episode is not deleted and the reason stays pending; when the
  /// episode is unpinned every pending reason is evaluated again the same
  /// way. The file is unlinked after the commit. A player that pins and then
  /// asks for the local path queues behind this transaction and so finds
  /// either the row (aborted) or no row (it streams), never a deleted file.
  /// Nothing here throws for a missing row.
  Future<void> deleteAutomatically(
    Uri feedUrl,
    String guid, {
    required String attemptId,
    required DeletionReason reason,
  });

  /// Stops a pending transfer and forgets it (back to "not downloaded"),
  /// deleting what was received. A finished or failed download is not
  /// affected: use [delete].
  Future<void> cancel(Uri feedUrl, String guid);

  /// Starts a failed download again as a fresh attempt, from the stored
  /// episode, with the current "Download using mobile data" setting (also for
  /// an automatic download: the user asked for it) and keeping its automatic
  /// flag. It stays failed when the episode is not stored. Other states:
  /// nothing.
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
