/// Offline copies of episodes (product spec S11).
///
/// Pure Dart: the drift manager and the background downloader live in
/// `data/`.
library;

/// Where a requested download stands. An episode with no download at all is
/// "not downloaded" and has no [EpisodeDownload].
enum DownloadStatus {
  /// Requested, waiting for a download slot.
  queued,

  /// Receiving the file; see [EpisodeDownload.progress].
  downloading,

  /// Paused by the system or the engine (the engine does not say why). With
  /// mobile data not allowed (S5) a transfer waits for Wi-Fi, but the engine
  /// does not report that: it shows as [queued]. The UI explains the wait by
  /// combining [EpisodeDownload.wifiOnly] with the current network type. The
  /// "Download using mobile data" switch only applies to downloads requested
  /// afterwards.
  paused,

  /// The file is on the device and plays offline.
  downloaded,

  /// Stopped with [EpisodeDownload.failure] (including "interrupted", when the
  /// app did not see the transfer end); [DownloadManager.retry] tries again.
  failed,
}

/// Why a download failed; the UI turns it into a localized message.
enum DownloadFailure {
  /// No connection, or it dropped.
  network,

  /// The server answered with an error status.
  server,

  /// The server no longer has the file (HTTP 404).
  notFound,

  /// The file could not be written (no space, no access).
  storage,

  /// The engine finished with a file that is not provably whole (empty,
  /// shorter than expected, a partial response, or no response information).
  incomplete,

  /// The app was not watching when the transfer ended or stopped (killed,
  /// restarted, the engine lost it): nothing is trusted, so the user retries.
  interrupted,

  unknown,
}

/// The download of one episode, keyed by feed URL (see `normalizeFeedUrl`)
/// and GUID.
class EpisodeDownload {
  const EpisodeDownload({
    required this.feedUrl,
    required this.guid,
    required this.status,
    this.bytes = 0,
    this.totalBytes,
    this.failure,
    required this.createdAt,
    this.completedAt,
    this.wifiOnly = false,
    this.auto = false,
    this.attemptId = '',
  });

  final Uri feedUrl;
  final String guid;
  final DownloadStatus status;

  /// Bytes received; the file size once [DownloadStatus.downloaded].
  final int bytes;

  /// Expected size in bytes; null while unknown.
  final int? totalBytes;

  /// Set only while [status] is [DownloadStatus.failed].
  final DownloadFailure? failure;

  /// When the download was requested, in UTC.
  final DateTime createdAt;

  /// When the file was complete, in UTC; null until then.
  final DateTime? completedAt;

  /// Whether this attempt was requested Wi-Fi only (mobile data not allowed
  /// for it). Known only for attempts requested while the app has been
  /// running: after a restart an attempt that is still live reports false (no
  /// claim), and the flag means nothing once the download is not [isActive].
  final bool wifiOnly;

  /// Whether the auto-downloader requested this download (S11), as opposed
  /// to the user. Only automatic downloads count against the keep limit.
  final bool auto;

  /// Identifies the current attempt of this download (a retry starts a new
  /// one); automatic deletions name the attempt they decided about. Not part
  /// of equality.
  final String attemptId;

  /// Received share, `0..1`; null while the total is unknown.
  double? get progress {
    final total = totalBytes;
    if (status == DownloadStatus.downloaded) return 1;
    if (total == null || total <= 0) return null;
    return (bytes / total).clamp(0.0, 1.0);
  }

  /// Queued, downloading or paused: a transfer is pending.
  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.paused;

  @override
  bool operator ==(Object other) =>
      other is EpisodeDownload &&
      other.feedUrl == feedUrl &&
      other.guid == guid &&
      other.status == status &&
      other.bytes == bytes &&
      other.totalBytes == totalBytes &&
      other.failure == failure &&
      other.createdAt == createdAt &&
      other.completedAt == completedAt &&
      other.wifiOnly == wifiOnly &&
      other.auto == auto;

  @override
  int get hashCode => Object.hash(
    feedUrl,
    guid,
    status,
    bytes,
    totalBytes,
    failure,
    createdAt,
    completedAt,
    wifiOnly,
    auto,
  );

  @override
  String toString() =>
      'EpisodeDownload($guid, ${status.name}, $bytes/$totalBytes'
      '${failure == null ? '' : ', ${failure!.name}'}'
      '${auto ? ', auto' : ''})';
}
