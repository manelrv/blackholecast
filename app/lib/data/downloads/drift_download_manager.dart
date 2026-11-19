import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../domain/download.dart';
import '../../domain/download_manager.dart';
import '../../domain/downloader.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../database/app_database.dart';
import 'download_naming.dart';

/// [DownloadManager] on the `downloads` table, over a [Downloader].
///
/// The table is the record of what the user asked for and of what is on the
/// device; the [Downloader] only moves bytes. Every change goes through one
/// queue, so reports of the engine, user commands and the start-up
/// reconciliation never interleave. Files live in [Downloader.directory],
/// named by [downloadFileName]; the table stores that name, not a path.
class DriftDownloadManager implements DownloadManager {
  DriftDownloadManager(
    this._db,
    this._downloader,
    this._settings, {
    required this._userAgent,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Downloader _downloader;
  final PlaybackSettingsRepository _settings;
  final String _userAgent;
  final DateTime Function() _clock;

  StreamSubscription<DownloaderUpdate>? _updatesSub;
  StreamSubscription<bool>? _settingsSub;
  Future<void> _tail = Future.value();
  String? _directory;
  var _allowMobile = defaultAllowMobileData;
  var _disposed = false;

  /// Last stored percent per running task, to write progress once a percent.
  final _percent = <String, int>{};

  /// Cancels this manager asked for whose "canceled" report is still due.
  final _expectedCancels = <String, int>{};

  /// Completes when every queued change is done.
  @visibleForTesting
  Future<void> get idle async {
    while (true) {
      final tail = _tail;
      await tail;
      if (identical(tail, _tail)) return;
    }
  }

  Future<T> _run<T>(Future<T> Function() body) {
    final result = _tail.then((_) => body());
    _tail = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<String> _dir() async {
    final cached = _directory;
    if (cached != null) return cached;
    final path = await _downloader.directory();
    await Directory(path).create(recursive: true);
    return _directory = path;
  }

  Future<File> _file(String localPath) async =>
      File('${await _dir()}/$localPath');

  static String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  static String _taskId(DownloadRow row) => taskIdOfFileName(row.localPath);

  static DownloadStatus _status(DownloadRow row) =>
      DownloadStatus.values.asNameMap()[row.state] ?? DownloadStatus.failed;

  static EpisodeDownload _toDownload(DownloadRow row) => EpisodeDownload(
    feedUrl: Uri.parse(row.feedUrl),
    guid: row.guid,
    status: _status(row),
    bytes: row.bytes,
    totalBytes: row.total,
    failure: row.error == null
        ? null
        : (DownloadFailure.values.asNameMap()[row.error] ??
              DownloadFailure.unknown),
    createdAt: row.createdAt,
    completedAt: row.completedAt,
  );

  // --- start and reconcile ---

  @override
  Future<void> start() async {
    if (_updatesSub != null) return;
    // Listen first: the downloader delivers its backlog from start().
    _updatesSub = _downloader.updates.listen(
      (update) =>
          unawaited(_run(() => _apply(update)).catchError((Object _) {})),
    );
    _allowMobile = (await _settings.watch().first).allowMobileData;
    _settingsSub = _settings
        .watch()
        .map((s) => s.allowMobileData)
        .distinct()
        .listen(_onAllowMobile);
    await _downloader.start();
    await _run(_reconcile);
  }

  void _onAllowMobile(bool allow) {
    if (allow == _allowMobile) return;
    _allowMobile = allow;
    unawaited(_run(_rescheduleActive).catchError((Object _) {}));
  }

  /// Restarts every pending transfer with the new network policy.
  Future<void> _rescheduleActive() async {
    final rows = await _db.select(_db.downloads).get();
    for (final row in rows) {
      if (!_toDownload(row).isActive) continue;
      final url = await _enclosureUrl(row.feedUrl, row.guid);
      if (url == null) continue;
      _expectedCancels.update(_taskId(row), (n) => n + 1, ifAbsent: () => 1);
      await _downloader.cancel(_taskId(row));
      await _startTransfer(row, url);
    }
  }

  Future<void> _reconcile() async {
    _expectedCancels.clear();
    final dir = await _dir();
    final tasks = {for (final t in await _downloader.tasks()) t.taskId: t};
    final rows = await _db.select(_db.downloads).get();
    final rowTasks = <String>{};
    for (final row in rows) {
      final taskId = _taskId(row);
      rowTasks.add(taskId);
      switch (_status(row)) {
        case DownloadStatus.downloaded:
          if (!await File('$dir/${row.localPath}').exists()) {
            await _deleteRow(row);
          }
        case DownloadStatus.failed:
          break;
        case DownloadStatus.queued ||
            DownloadStatus.downloading ||
            DownloadStatus.paused:
          final task = tasks[taskId];
          if (task != null) {
            await _apply(task);
            continue;
          }
          // The engine lost it (app killed, data cleared): start it again.
          final url = await _enclosureUrl(row.feedUrl, row.guid);
          if (url == null) {
            await _deleteRow(row);
          } else {
            await _startTransfer(row, url);
          }
      }
    }
    for (final task in tasks.values) {
      if (rowTasks.contains(task.taskId)) continue;
      await _downloader.cancel(task.taskId);
      await _downloader.forget(task.taskId);
    }
    // Files that no download record accounts for are leftovers.
    final keep = {
      for (final row in await _db.select(_db.downloads).get())
        if (_status(row) != DownloadStatus.failed) row.localPath,
    };
    await for (final entity in Directory(dir).list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!keep.contains(name)) await _deleteFile(entity);
    }
  }

  // --- reports of the engine ---

  Future<void> _apply(DownloaderUpdate update) async {
    if (_disposed) return;
    final row = await _byTask(update.taskId);
    if (row == null) {
      // Nobody asked for this transfer (or it was just cancelled).
      final due = _expectedCancels[update.taskId] ?? 0;
      if (update.status == DownloaderStatus.canceled && due > 0) {
        _countCancel(update.taskId);
      } else if (update.status == DownloaderStatus.enqueued ||
          update.status == DownloaderStatus.running ||
          update.status == DownloaderStatus.paused) {
        await _downloader.cancel(update.taskId);
      }
      if (update.status != DownloaderStatus.canceled || due == 0) {
        await _downloader.forget(update.taskId);
      }
      return;
    }
    final current = _status(row);
    if (current == DownloadStatus.downloaded) return;
    final id = _taskId(row);
    switch (update.status) {
      case DownloaderStatus.enqueued:
        final waitsForWifi =
            !_allowMobile && await _runningCount() < downloadConcurrency;
        await _setState(
          row,
          waitsForWifi ? DownloadStatus.paused : DownloadStatus.queued,
        );
      case DownloaderStatus.running:
        final expected = update.expectedBytes;
        final total = expected != null && expected > 0 ? expected : row.total;
        final progress = update.progress;
        final percent = progress == null ? -1 : (progress * 100).floor();
        if (current == DownloadStatus.downloading && _percent[id] == percent) {
          return;
        }
        _percent[id] = percent;
        await (_db.update(_db.downloads)..where(_is(row))).write(
          DownloadsCompanion(
            state: Value(DownloadStatus.downloading.name),
            bytes: Value(
              progress != null && total != null
                  ? (progress * total).round()
                  : row.bytes,
            ),
            total: Value(total),
            error: const Value(null),
          ),
        );
      case DownloaderStatus.paused:
        await _setState(row, DownloadStatus.paused);
      case DownloaderStatus.complete:
        _percent.remove(id);
        final file = await _file(row.localPath);
        if (await file.exists()) {
          final size = await file.length();
          await (_db.update(_db.downloads)..where(_is(row))).write(
            DownloadsCompanion(
              state: Value(DownloadStatus.downloaded.name),
              bytes: Value(size),
              total: Value(size),
              error: const Value(null),
              completedAt: Value(_clock().toUtc()),
            ),
          );
        } else {
          await _fail(row, DownloadFailure.storage);
        }
        await _downloader.forget(id);
      case DownloaderStatus.failed:
        await _fail(row, update.failure ?? DownloadFailure.unknown);
        await _downloader.forget(id);
      case DownloaderStatus.canceled:
        if (_countCancel(id)) return;
        await _fail(row, DownloadFailure.unknown);
        await _downloader.forget(id);
    }
  }

  /// Consumes one expected cancel report; false when none was expected.
  bool _countCancel(String taskId) {
    final due = _expectedCancels[taskId] ?? 0;
    if (due == 0) return false;
    if (due == 1) {
      _expectedCancels.remove(taskId);
    } else {
      _expectedCancels[taskId] = due - 1;
    }
    return true;
  }

  Future<int> _runningCount() async {
    final count = _db.downloads.guid.count();
    final query = _db.selectOnly(_db.downloads)
      ..addColumns([count])
      ..where(_db.downloads.state.equals(DownloadStatus.downloading.name));
    return (await query.getSingle()).read(count) ?? 0;
  }

  Future<void> _fail(DownloadRow row, DownloadFailure failure) async {
    _percent.remove(_taskId(row));
    await _deleteFile(await _file(row.localPath));
    await (_db.update(_db.downloads)..where(_is(row))).write(
      DownloadsCompanion(
        state: Value(DownloadStatus.failed.name),
        error: Value(failure.name),
      ),
    );
  }

  Future<void> _setState(DownloadRow row, DownloadStatus status) async {
    if (row.state == status.name) return;
    await (_db.update(
      _db.downloads,
    )..where(_is(row))).write(DownloadsCompanion(state: Value(status.name)));
  }

  // --- queries ---

  Expression<bool> Function($DownloadsTable) _is(DownloadRow row) =>
      (t) => t.feedUrl.equals(row.feedUrl) & t.guid.equals(row.guid);

  Future<DownloadRow?> _byTask(String taskId) => (_db.select(
    _db.downloads,
  )..where((t) => t.localPath.like('$taskId.%'))).getSingleOrNull();

  Future<DownloadRow?> _row(Uri feedUrl, String guid) =>
      (_db.select(_db.downloads)..where(
            (t) => t.feedUrl.equals(_key(feedUrl)) & t.guid.equals(guid),
          ))
          .getSingleOrNull();

  Future<Uri?> _enclosureUrl(String feedUrl, String guid) async {
    final episode =
        await (_db.select(_db.episodes)
              ..where((e) => e.feedUrl.equals(feedUrl) & e.guid.equals(guid)))
            .getSingleOrNull();
    return episode == null ? null : Uri.tryParse(episode.enclosureUrl);
  }

  @override
  Stream<List<EpisodeDownload>> watchAll() =>
      (_db.select(_db.downloads)..orderBy([
            (t) => OrderingTerm.desc(t.createdAt),
            (t) => OrderingTerm.asc(t.guid),
          ]))
          .watch()
          .map((rows) => List.unmodifiable(rows.map(_toDownload)));

  @override
  Stream<Map<String, EpisodeDownload>> watchPodcast(Uri feedUrl) =>
      (_db.select(
        _db.downloads,
      )..where((t) => t.feedUrl.equals(_key(feedUrl)))).watch().map(
        (rows) => Map.unmodifiable({
          for (final row in rows) row.guid: _toDownload(row),
        }),
      );

  @override
  Stream<int> watchTotalBytes() {
    final sum = _db.downloads.bytes.sum();
    final query = _db.selectOnly(_db.downloads)
      ..addColumns([sum])
      ..where(_db.downloads.state.equals(DownloadStatus.downloaded.name));
    return query.watchSingle().map((r) => r.read(sum) ?? 0);
  }

  @override
  Future<EpisodeDownload?> get(Uri feedUrl, String guid) async {
    final row = await _row(feedUrl, guid);
    return row == null ? null : _toDownload(row);
  }

  @override
  Future<String?> localPath(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row == null || _status(row) != DownloadStatus.downloaded) return null;
    final file = await _file(row.localPath);
    if (await file.exists()) return file.path;
    await _deleteRow(row);
    return null;
  });

  // --- commands ---

  @override
  Future<void> enqueue(Podcast podcast, Episode episode) => _run(() async {
    final feed = _key(podcast.feedUrl);
    final existing = await _row(podcast.feedUrl, episode.guid);
    if (existing != null && _status(existing) != DownloadStatus.failed) return;
    final allow = (await _settings.watch().first).allowMobileData;
    final fileName = downloadFileName(
      podcast.feedUrl,
      episode.guid,
      episode.enclosure.url,
      episode.enclosure.mimeType,
    );
    final row = DownloadRow(
      feedUrl: feed,
      guid: episode.guid,
      localPath: fileName,
      bytes: 0,
      total: episode.enclosure.lengthBytes,
      state: DownloadStatus.queued.name,
      createdAt: _clock().toUtc(),
    );
    await _db.into(_db.downloads).insertOnConflictUpdate(row);
    await _startTransfer(row, episode.enclosure.url, allowMobile: allow);
  });

  /// Hands the transfer to the downloader; the row becomes queued, or failed
  /// when the downloader cannot schedule it.
  Future<void> _startTransfer(
    DownloadRow row,
    Uri url, {
    bool? allowMobile,
  }) async {
    _percent.remove(_taskId(row));
    await (_db.update(_db.downloads)..where(_is(row))).write(
      DownloadsCompanion(
        state: Value(DownloadStatus.queued.name),
        bytes: const Value(0),
        error: const Value(null),
      ),
    );
    var accepted = false;
    try {
      accepted = await _downloader.enqueue(
        DownloadRequest(
          taskId: _taskId(row),
          url: url,
          fileName: row.localPath,
          headers: {'User-Agent': _userAgent},
          requiresWifi: !(allowMobile ?? _allowMobile),
        ),
      );
    } catch (_) {}
    if (!accepted) await _fail(row, DownloadFailure.unknown);
  }

  @override
  Future<void> retry(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row == null || _status(row) != DownloadStatus.failed) return;
    final url = await _enclosureUrl(row.feedUrl, row.guid);
    if (url == null) return;
    final allow = (await _settings.watch().first).allowMobileData;
    await _startTransfer(row, url, allowMobile: allow);
  });

  @override
  Future<void> cancel(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row == null || !_toDownload(row).isActive) return;
    await _remove(row);
  });

  @override
  Future<void> delete(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row != null) await _remove(row);
  });

  @override
  Future<void> deletePodcast(Uri feedUrl) => _run(() async {
    final rows = await (_db.select(
      _db.downloads,
    )..where((t) => t.feedUrl.equals(_key(feedUrl)))).get();
    for (final row in rows) {
      await _remove(row);
    }
  });

  @override
  Future<void> deleteAll() => _run(() async {
    for (final row in await _db.select(_db.downloads).get()) {
      await _remove(row);
    }
  });

  /// Stops its transfer if pending, deletes the file and the row.
  Future<void> _remove(DownloadRow row) async {
    final id = _taskId(row);
    if (_toDownload(row).isActive) {
      _expectedCancels.update(id, (n) => n + 1, ifAbsent: () => 1);
      _percent.remove(id);
      try {
        await _downloader.cancel(id);
      } catch (_) {}
    }
    await _deleteRow(row);
  }

  Future<void> _deleteRow(DownloadRow row) async {
    await _deleteFile(await _file(row.localPath));
    await (_db.delete(_db.downloads)..where(_is(row))).go();
  }

  Future<void> _deleteFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Best effort: the next reconciliation retries.
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _updatesSub?.cancel();
    await _settingsSub?.cancel();
    await idle;
    await _downloader.dispose();
  }
}
