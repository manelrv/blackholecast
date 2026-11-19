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
  /// mobile data not allowed (S5) a transfer waits for Wi-Fi, but that shows
  /// as [queued]: the engine does not report it. The "Download using mobile
  /// data" switch only applies to downloads requested afterwards; an attempt
  /// keeps the policy it was enqueued with.
  paused,

  /// The file is on the device and plays offline.
  downloaded,

  /// Stopped with [EpisodeDownload.failure]; [DownloadManager.retry] tries
  /// again.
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

  /// The engine finished with fewer bytes than the expected size.
  incomplete,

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
      other.completedAt == completedAt;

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
  );

  @override
  String toString() =>
      'EpisodeDownload($guid, ${status.name}, $bytes/$totalBytes'
      '${failure == null ? '' : ', ${failure!.name}'})';
}
