import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' as bgd;
import 'package:flutter/foundation.dart' show debugPrint;

import '../../domain/download.dart';
import '../../domain/downloader.dart';

/// Group of every task of this app's episode downloads.
const _group = 'episodes';

/// Sub-directory of the application support directory (private to the app,
/// not visible to the user) that holds the files.
const _subdirectory = 'downloads';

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
      // Tasks present in the records but missing from the native queue.
      doRescheduleKilledTasks: true,
      autoCleanDatabase: true,
    );
  }

  @override
  Future<String> directory() async {
    final probe = bgd.DownloadTask(
      url: 'https://localhost/',
      filename: 'probe',
      directory: _subdirectory,
      baseDirectory: bgd.BaseDirectory.applicationSupport,
    );
    return File(await probe.filePath()).parent.path;
  }

  @override
  Future<bool> enqueue(DownloadRequest request) => _fd.enqueue(
    bgd.DownloadTask(
      taskId: request.taskId,
      url: request.url.toString(),
      headers: request.headers,
      filename: request.fileName,
      directory: _subdirectory,
      baseDirectory: bgd.BaseDirectory.applicationSupport,
      group: _group,
      updates: bgd.Updates.statusAndProgress,
      requiresWiFi: request.requiresWifi,
      // Lets Android resume past WorkManager's 9-minute limit.
      allowPause: true,
      retries: 2,
    ),
  );

  @override
  Future<void> cancel(String taskId) async {
    await _fd.cancelTaskWithId(taskId);
    await _fd.database.deleteRecordWithId(taskId);
  }

  @override
  Future<List<DownloaderUpdate>> tasks() async => [
    for (final record in await _fd.database.allRecords(group: _group))
      downloaderRecordFor(record),
  ];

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
      bgd.TaskStatusUpdate(:final task, :final status, :final exception) =>
        _fromStatus(task.taskId, status, exception),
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
  bgd.TaskFileSystemException() => DownloadFailure.storage,
  _ => DownloadFailure.unknown,
};
