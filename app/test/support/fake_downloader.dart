import 'dart:async';
import 'dart:io';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/downloader.dart';

/// In-memory [Downloader]: nothing touches the network or a platform channel.
///
/// Requests are recorded and stay enqueued until the test drives them with
/// [emit], [progress], [complete] or [fail]. Files go to [directoryPath]
/// (a temp directory owned by the test).
class FakeDownloader implements Downloader {
  FakeDownloader(this.directoryPath);

  final String directoryPath;
  final _updates = StreamController<DownloaderUpdate>.broadcast(sync: true);
  final requests = <DownloadRequest>[];
  final canceled = <String>[];
  final forgotten = <String>[];
  final known = <String, DownloaderUpdate>{};
  var started = 0;

  /// When set, [tasks] answers this (a snapshot that is out of date) instead
  /// of the live state; [task] still reads the live record.
  List<DownloaderUpdate>? snapshotOverride;

  /// Runs inside [start], like backlog the engine delivers on start.
  Future<void> Function()? onStart;

  /// Runs inside [tasks], before it answers (live updates can arrive then).
  Future<void> Function()? onTasks;

  /// Runs inside [cancel], before the task is dropped.
  Future<void> Function(String taskId)? onCancel;
  var disposed = false;

  /// What [enqueue] answers.
  bool acceptEnqueue = true;

  @override
  Stream<DownloaderUpdate> get updates => _updates.stream;

  @override
  Future<void> start() async {
    started++;
    await onStart?.call();
  }

  @override
  Future<String> directory() async => directoryPath;

  @override
  Future<bool> enqueue(DownloadRequest request) async {
    requests.add(request);
    if (!acceptEnqueue) return false;
    known[request.taskId] = DownloaderUpdate(
      request.taskId,
      DownloaderStatus.enqueued,
    );
    return true;
  }

  @override
  Future<void> cancel(String taskId) async {
    canceled.add(taskId);
    await onCancel?.call(taskId);
    known.remove(taskId);
  }

  @override
  Future<List<DownloaderUpdate>> tasks() async {
    await onTasks?.call();
    return snapshotOverride ?? [...known.values];
  }

  @override
  Future<DownloaderUpdate?> task(String taskId) async => known[taskId];

  @override
  Future<void> forget(String taskId) async {
    forgotten.add(taskId);
    known.remove(taskId);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _updates.close();
  }

  /// Pretends the engine knows a task (e.g. one that survived a restart).
  void seedTask(DownloaderUpdate update) => known[update.taskId] = update;

  /// Delivers [update] to the listeners.
  void emit(DownloaderUpdate update) {
    known[update.taskId] = update;
    _updates.add(update);
  }

  void running(String taskId, {double? progress, int? expectedBytes}) => emit(
    DownloaderUpdate(
      taskId,
      DownloaderStatus.running,
      progress: progress,
      expectedBytes: expectedBytes,
    ),
  );

  void enqueued(String taskId) =>
      emit(DownloaderUpdate(taskId, DownloaderStatus.enqueued));

  /// Writes [bytes] bytes to the request's file and reports completion.
  Future<void> complete(
    String taskId, {
    int bytes = 1000,
    int? httpStatus,
    String? contentRange,
  }) async {
    final request = requests.lastWhere((r) => r.taskId == taskId);
    await File('$directoryPath/${request.fileName}')
        .writeAsBytes(List.filled(bytes, 1));
    emit(
      DownloaderUpdate(
        taskId,
        DownloaderStatus.complete,
        progress: 1,
        httpStatus: httpStatus,
        contentRange: contentRange,
      ),
    );
  }

  void fail(String taskId, DownloadFailure failure) =>
      emit(DownloaderUpdate(taskId, DownloaderStatus.failed, failure: failure));
}
