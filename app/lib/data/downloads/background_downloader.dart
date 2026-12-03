import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' as bgd;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform;

import '../../domain/download.dart';
import '../../domain/downloader.dart';
import '../app_storage.dart';
import '../network/windows_tls.dart';

/// Group of every task of this app's episode downloads.
const _group = 'episodes';

/// Sub-directory of the application support directory (private to the app,
/// not visible to the user) that holds the files.
const _subdirectory = 'downloads';

/// Where the downloads live on [platform], as the base folder and the folder
/// under it that `background_downloader` takes. Everywhere it is `downloads/`
/// in the application support folder; on Windows that is Roaming, so the
/// folder is the one of [appDataDirectory] (local app data), which the
/// dependency can only be given as an absolute path from the root. A UNC
/// folder (`\\host\share\...`) cannot be: the dependency strips the leading
/// backslashes of a task directory, which would turn it into a relative path.
/// Then the downloads stay in the application support folder, as on every
/// other platform.
Future<(bgd.BaseDirectory, String)> downloadsLocationFor(
  TargetPlatform platform, {
  Future<Directory> Function()? appData,
}) async {
  if (platform != TargetPlatform.windows) {
    return (bgd.BaseDirectory.applicationSupport, _subdirectory);
  }
  final dir = await (appData ?? appDataDirectory)();
  if (dir.path.startsWith(r'\\')) {
    return (bgd.BaseDirectory.applicationSupport, _subdirectory);
  }
  return (bgd.BaseDirectory.root, '${dir.path}\\$_subdirectory');
}

/// Runs in the desktop engine's task isolate before a task starts (a
/// `TaskOptions.beforeTaskStart` callback; it must be top level). That
/// isolate has its own [HttpOverrides.global] and builds its HTTP client
/// lazily, so this is the place for the Windows TLS fallback to be installed.
/// Starts the task (null).
@pragma('vm:entry-point')
Future<bgd.TaskStatusUpdate?> installWindowsTlsInTaskIsolate(
  bgd.Task task,
) async {
  installWindowsTlsFallback();
  return null;
}

/// The options of a download task on [platform]: the Windows TLS hook there,
/// none elsewhere (on mobile `beforeTaskStart` is a native callback, which no
/// other platform needs).
bgd.TaskOptions? downloadTaskOptionsFor(TargetPlatform platform) =>
    platform == TargetPlatform.windows
    ? bgd.TaskOptions(beforeTaskStart: installWindowsTlsInTaskIsolate)
    : null;

/// [Downloader] over `background_downloader` (URLSession on iOS, WorkManager
/// on Android): transfers go on while the app is in the background and
/// survive a restart.
///
/// The platform side is only touched from [start] on (and by the commands),
/// never by constructing the object.
class BackgroundDownloader implements Downloader {
  BackgroundDownloader({bgd.FileDownloader Function()? downloader})
    : _downloader = downloader ?? bgd.FileDownloader.new;

  final bgd.FileDownloader Function() _downloader;
  final _updates = StreamController<DownloaderUpdate>.broadcast();
  StreamSubscription<bgd.TaskUpdate>? _sub;

  bgd.FileDownloader get _fd => _downloader();

  @override
  Stream<DownloaderUpdate> get updates => _updates.stream;

  @override
  Future<void> start() async {
    // Listen before start(): it delivers what finished in the background.
    _sub ??= _fd.updates.listen((update) {
      if (update.task.group != _group) return;
      final mapped = downloaderUpdateFor(update);
      if (mapped != null) _updates.add(mapped);
    });
    try {
      // At most `downloadConcurrency` transfers run; the rest wait natively.
      await _fd.configure(
        globalConfig: (
          bgd.Config.holdingQueue,
          (downloadConcurrency, null, null),
        ),
      );
    } catch (e) {
      debugPrint('Download queue limit not applied (${e.runtimeType}).');
    }
    await _fd.start(
      // Keep the records of unfinished tasks across restarts.
      doTrackTasks: true,
      // Never let the dependency declare a task complete because a file
      // exists at its destination (background_downloader 9.6.6,
      // `file_downloader.dart` start and `base_downloader.dart`
      // trackTasks): a destination file of an unfinished download may be
      // truncated, so completion is only ever what the engine reports.
      markDownloadedComplete: false,
      // Never: the dependency would run a task that the OS killed again under
      // the same id and destination (`rescheduleKilledTasks`), which can
      // overwrite a completed copy. Nothing is recovered: a task that is gone
      // at start-up is shown as interrupted and the user retries (see
      // [tasks]).
      doRescheduleKilledTasks: false,
      autoCleanDatabase: true,
    );
  }

  @override
  Future<String> directory() async {
    final (base, dir) = await downloadsLocationFor(defaultTargetPlatform);
    final probe = bgd.DownloadTask(
      url: 'https://localhost/',
      filename: 'probe',
      directory: dir,
      baseDirectory: base,
    );
    return File(await probe.filePath()).parent.path;
  }

  @override
  Future<bool> enqueue(DownloadRequest request) async {
    final (base, dir) = await downloadsLocationFor(defaultTargetPlatform);
    return _fd.enqueue(
      bgd.DownloadTask(
        taskId: request.taskId,
        url: request.url.toString(),
        headers: request.headers,
        filename: request.fileName,
        directory: dir,
        baseDirectory: base,
        group: _group,
        updates: bgd.Updates.statusAndProgress,
        requiresWiFi: request.requiresWifi,
        // Lets Android resume past WorkManager's 9-minute limit.
        allowPause: true,
        retries: 2,
        options: downloadTaskOptionsFor(defaultTargetPlatform),
      ),
    );
  }

  @override
  Future<void> cancel(String taskId) async {
    await _fd.cancelTaskWithId(taskId);
    await _fd.database.deleteRecordWithId(taskId);
  }

  @override
  Future<List<DownloaderUpdate>> tasks() async {
    final records = await _fd.database.allRecords(group: _group);
    final alive = (await _fd.allTaskIds(group: _group)).toSet();
    // Only what is alive (or finished or paused) is listed. The manager
    // trusts a pending task only if it is listed, and never a record of a
    // completion (records carry no HTTP metadata).
    return liveTaskUpdates(records, alive);
  }

  @override
  Future<void> forget(String taskId) => _fd.database.deleteRecordWithId(taskId);

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _updates.close();
  }
}

/// The domain report for an update of `background_downloader`; null when it
/// carries nothing (progress markers for failed, cancelled, waiting or
/// paused are covered by the status updates).
DownloaderUpdate? downloaderUpdateFor(bgd.TaskUpdate update) =>
    switch (update) {
      bgd.TaskStatusUpdate(
        :final task,
        :final status,
        :final exception,
        :final responseStatusCode,
        :final responseHeaders,
      ) =>
        _withResponse(
          _fromStatus(task.taskId, status, exception),
          responseStatusCode,
          responseHeaders,
        ),
      bgd.TaskProgressUpdate(
        :final task,
        :final progress,
        :final expectedFileSize,
      ) =>
        progress < 0
            ? null
            : DownloaderUpdate(
                task.taskId,
                DownloaderStatus.running,
                progress: progress,
                expectedBytes: expectedFileSize > 0 ? expectedFileSize : null,
              ),
    };

/// The reports of the tasks that are still there: finished records, and
/// pending or paused records whose task is among [aliveIds] (the native
/// queue). A pending or paused record without a native task was killed with
/// the app and is not listed. An id the native queue lists that has no record
/// yet counts as enqueued.
List<DownloaderUpdate> liveTaskUpdates(
  Iterable<bgd.TaskRecord> records,
  Set<String> aliveIds,
) {
  final recorded = {for (final r in records) r.taskId};
  return [
    for (final record in records)
      if (record.status.isFinalState || aliveIds.contains(record.taskId))
        downloaderRecordFor(record),
    for (final id in aliveIds)
      if (!recorded.contains(id))
        DownloaderUpdate(id, DownloaderStatus.enqueued),
  ];
}

/// The domain report for a stored task record.
DownloaderUpdate downloaderRecordFor(bgd.TaskRecord record) {
  final base = _fromStatus(record.taskId, record.status, record.exception);
  return DownloaderUpdate(
    base.taskId,
    base.status,
    progress: record.progress >= 0 ? record.progress : null,
    expectedBytes: record.expectedFileSize > 0 ? record.expectedFileSize : null,
    failure: base.failure,
  );
}

/// [update] with the status code, `Content-Range` and `Content-Length` of the
/// final response.
DownloaderUpdate _withResponse(
  DownloaderUpdate update,
  int? statusCode,
  Map<String, String>? headers,
) {
  String? range;
  int? length;
  for (final entry in (headers ?? const <String, String>{}).entries) {
    final name = entry.key.toLowerCase();
    if (name == 'content-range') range = entry.value;
    if (name == 'content-length') {
      // Only a plain non-negative decimal number counts; anything else is as
      // good as absent.
      final text = entry.value.trim();
      length = RegExp(r'^\d+$').hasMatch(text) ? int.tryParse(text) : null;
    }
  }
  if (statusCode == null && range == null && length == null) return update;
  return DownloaderUpdate(
    update.taskId,
    update.status,
    progress: update.progress,
    expectedBytes: update.expectedBytes,
    failure: update.failure,
    httpStatus: statusCode,
    contentRange: range,
    contentLength: length,
  );
}

DownloaderUpdate _fromStatus(
  String taskId,
  bgd.TaskStatus status,
  bgd.TaskException? exception,
) => switch (status) {
  bgd.TaskStatus.enqueued => DownloaderUpdate(
    taskId,
    DownloaderStatus.enqueued,
  ),
  // Between retries the transfer is still on its way.
  bgd.TaskStatus.running || bgd.TaskStatus.waitingToRetry => DownloaderUpdate(
    taskId,
    DownloaderStatus.running,
  ),
  bgd.TaskStatus.paused => DownloaderUpdate(taskId, DownloaderStatus.paused),
  bgd.TaskStatus.complete => DownloaderUpdate(
    taskId,
    DownloaderStatus.complete,
  ),
  bgd.TaskStatus.canceled => DownloaderUpdate(
    taskId,
    DownloaderStatus.canceled,
  ),
  bgd.TaskStatus.notFound => DownloaderUpdate(
    taskId,
    DownloaderStatus.failed,
    failure: DownloadFailure.notFound,
  ),
  bgd.TaskStatus.failed => DownloaderUpdate(
    taskId,
    DownloaderStatus.failed,
    failure: _failureOf(exception),
  ),
};

DownloadFailure _failureOf(bgd.TaskException? exception) => switch (exception) {
  bgd.TaskHttpException(:final httpResponseCode) =>
    httpResponseCode == 404 ? DownloadFailure.notFound : DownloadFailure.server,
  bgd.TaskConnectionException() => DownloadFailure.network,
  bgd.TaskFileSystemException(:final description) =>
    _networkErrorText.hasMatch(description)
        ? DownloadFailure.network
        : DownloadFailure.storage,
  _ => DownloadFailure.unknown,
};

/// The desktop engine reports every `dart:io` `IOException` as a file system
/// failure, with the text of the exception, which starts with its type. These
/// are the network ones: a TLS handshake that fails (on Windows, a root
/// certificate the system has not installed yet) or a socket that drops.
final _networkErrorText = RegExp(
  r'^(HandshakeException|TlsException|CertificateException|SocketException|'
  r'HttpException|WebSocketException)\b',
);
