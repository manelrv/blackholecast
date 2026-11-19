import 'download.dart';

/// Transfers running at once; the rest wait their turn (S3).
const downloadConcurrency = 3;

/// What the transfer engine reports for one task.
enum DownloaderStatus { enqueued, running, paused, complete, failed, canceled }

/// A file to fetch.
class DownloadRequest {
  const DownloadRequest({
    required this.taskId,
    required this.url,
    required this.fileName,
    this.headers = const {},
    this.requiresWifi = true,
  });

  /// Identifies the task: unique per attempt to download an episode (the
  /// attempt's file name without its extension), so a report that names an
  /// earlier attempt is recognizably stale.
  final String taskId;
  final Uri url;

  /// File name inside [Downloader.directory].
  final String fileName;
  final Map<String, String> headers;

  /// When true the transfer only runs on a non-metered, non-cellular network.
  final bool requiresWifi;
}

/// A state or progress report of one task.
class DownloaderUpdate {
  const DownloaderUpdate(
    this.taskId,
    this.status, {
    this.progress,
    this.expectedBytes,
    this.failure,
    this.httpStatus,
    this.contentRange,
  });

  final String taskId;
  final DownloaderStatus status;

  /// `0..1` while running; null when unknown.
  final double? progress;

  /// Size of the file when the server told it.
  final int? expectedBytes;

  /// Set with [DownloaderStatus.failed].
  final DownloadFailure? failure;

  /// The HTTP status code of the final response, when the engine reports it
  /// (a completion); null otherwise.
  final int? httpStatus;

  /// The `Content-Range` header of the final response, if it had one.
  final String? contentRange;
}

/// The transfer engine under the download manager: background transfers that
/// survive the app being suspended or restarted. The real one wraps
/// `background_downloader`; tests use a fake.
abstract interface class Downloader {
  /// Reports of every task; listen before [start].
  Stream<DownloaderUpdate> get updates;

  /// Activates the engine and delivers what happened while the app was not
  /// running.
  Future<void> start();

  /// Absolute path of the private directory that holds the files.
  Future<String> directory();

  /// False when the task could not be scheduled.
  Future<bool> enqueue(DownloadRequest request);

  /// Stops a task; its partial data is dropped.
  Future<void> cancel(String taskId);

  /// The last known report of every task the engine still knows.
  Future<List<DownloaderUpdate>> tasks();

  /// The engine's current record of one task, read afresh; null when it has
  /// none or its task was killed (same filter as [tasks]).
  Future<DownloaderUpdate?> task(String taskId);

  /// Forgets the engine's record of a finished task.
  Future<void> forget(String taskId);

  Future<void> dispose();
}
