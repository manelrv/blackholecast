import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../domain/download.dart';
import '../../domain/download_manager.dart';
import '../../domain/downloader.dart';
import '../../domain/episode_player.dart';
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
/// named by [newDownloadFileName]; the table stores that name, not a path.
///
/// Every attempt to download an episode has its own task id and file name
/// (the row holds the current one), so a report or write of an earlier attempt
/// is recognized by its id and never touches the current one. Intent is
/// persisted before anything native or on disk is touched: removing a download
/// deletes the row first, then cancels the transfer and unlinks the file, and
/// start-up reconciliation finishes whatever a crash interrupted. Files are
/// only unlinked by names that pass [isManagedFileName].
class DriftDownloadManager implements DownloadManager {
  DriftDownloadManager(
    this._db,
    this._downloader,
    this._settings, {
    required this._userAgent,
    DateTime Function()? clock,
    this._player,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Downloader _downloader;
  final PlaybackSettingsRepository _settings;
  final String _userAgent;
  final DateTime Function() _clock;

  /// The player, looked up when needed (it is built after the manager): the
  /// sweep never deletes the episode it holds.
  final EpisodePlayer? Function()? _player;

  StreamSubscription<DownloaderUpdate>? _updatesSub;
  StreamSubscription<bool>? _settingsSub;
  Future<void> _tail = Future.value();
  String? _directory;
  var _allowMobile = defaultAllowMobileData;
  var _disposed = false;

  /// Last stored percent per running task, to write progress once a percent.
  final _percent = <String, int>{};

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

  /// Whether the row's stored name is one this very download owns: a bare
  /// hashed name whose hash is that of the row's feed URL and GUID. Anything
  /// else (a corrupt row, a name pointing at another episode's file) is never
  /// read, played or unlinked.
  static bool _owns(DownloadRow row, [String? name]) {
    final n = name ?? row.localPath;
    return isManagedFileName(n) &&
        n.startsWith(downloadKeyHash(Uri.parse(row.feedUrl), row.guid));
  }

  /// The file of a row, null when the row does not own its stored name.
  Future<File?> _fileOf(DownloadRow row) async =>
      _owns(row) ? File('${await _dir()}/${row.localPath}') : null;

  /// Unlinks the file called [name] (default: the row's) in the downloads
  /// directory, only if the row owns that name.
  Future<void> _unlinkOf(DownloadRow row, [String? name]) async {
    final n = name ?? row.localPath;
    if (!_owns(row, n)) return;
    await _deleteFile(File('${await _dir()}/$n'));
  }

  /// Unlinks every file of the attempt [taskId] (any extension) that no row
  /// claims.
  Future<void> _deleteFilesOfTask(String taskId) async {
    final claimed = {
      for (final r in await _db.select(_db.downloads).get()) r.localPath,
    };
    final dir = Directory(await _dir());
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (isManagedFileName(name) &&
          taskIdOfFileName(name) == taskId &&
          !claimed.contains(name)) {
        await _deleteFile(entity);
      }
    }
  }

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
    await sweepPlayedDownloads();
  }

  void _onAllowMobile(bool allow) {
    if (allow == _allowMobile) return;
    _allowMobile = allow;
    unawaited(_run(_rescheduleActive).catchError((Object _) {}));
  }

  /// Restarts every pending transfer with the current network policy.
  Future<void> _rescheduleActive() async {
    for (final row in await _db.select(_db.downloads).get()) {
      if (_toDownload(row).isActive) await _reschedule(row);
    }
  }

  /// A new attempt for a pending download; false when its episode is gone.
  Future<bool> _reschedule(DownloadRow row) async {
    // A finished file means the transfer already completed (see
    // [_adoptIfComplete]): restarting would throw the only copy away.
    if (await _adoptIfComplete(row)) return true;
    final url = await _enclosureUrl(row.feedUrl, row.guid);
    if (url == null) return false;
    await _startTransfer(row, url, renew: true, cancelOld: true);
    return true;
  }

  Future<void> _reconcile() async {
    final dir = await _dir();
    final tasks = {for (final t in await _downloader.tasks()) t.taskId: t};
    final wanted = {
      for (final p in await _db.select(_db.podcasts).get())
        p.feedUrl: !p.removed,
    };
    final unwanted = <DownloadRow>[];
    final rows = await _db.select(_db.downloads).get();
    for (final row in rows) {
      if (!_owns(row)) {
        // Not a name this download owns: nothing to unlink, nothing to trust.
        await _deleteRow(row);
      } else if (wanted[row.feedUrl] != true) {
        // Its podcast is unsubscribed (or never subscribed): an unsubscribe
        // that was interrupted before cleaning up.
        unwanted.add(row);
      }
    }
    await _removeRows(unwanted);
    for (final row in await _db.select(_db.downloads).get()) {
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
          final task = tasks[_taskId(row)];
          if (task == null) {
            // The engine lost it (app killed, data cleared): a finished file
            // is adopted, otherwise start it again.
            if (!await _reschedule(row)) await _remove(row);
          } else if (_policyChanged(task)) {
            // The network policy changed before the transfer was restarted.
            if (!await _reschedule(row)) await _apply(task);
          } else {
            await _apply(task);
          }
      }
    }
    // Transfers that no row wants (a cancel or delete that was interrupted).
    final rowTasks = {
      for (final row in await _db.select(_db.downloads).get()) _taskId(row),
    };
    for (final task in await _downloader.tasks()) {
      if (rowTasks.contains(task.taskId)) continue;
      await _downloader.cancel(task.taskId);
      await _downloader.forget(task.taskId);
    }
    // Files that no row wants are leftovers; only our own names are touched.
    final keep = {
      for (final row in await _db.select(_db.downloads).get())
        if (_status(row) != DownloadStatus.failed) row.localPath,
    };
    await for (final entity in Directory(dir).list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (isManagedFileName(name) && !keep.contains(name)) {
        await _deleteFile(entity);
      }
    }
  }

  /// Whether a pending engine task was scheduled with another network policy
  /// than the current setting asks for.
  bool _policyChanged(DownloaderUpdate task) {
    final pending =
        task.status == DownloaderStatus.enqueued ||
        task.status == DownloaderStatus.running ||
        task.status == DownloaderStatus.paused;
    final requiresWifi = task.requiresWifi;
    return pending && requiresWifi != null && requiresWifi == _allowMobile;
  }

  // --- reports of the engine ---

  Future<void> _apply(DownloaderUpdate update) async {
    if (_disposed) return;
    final row = await _byTask(update.taskId);
    if (row == null) {
      // Not the current attempt of any download: an earlier attempt, or a
      // transfer nobody wants. It must not touch anything that is current.
      await _dropStale(update);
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
        final file = await _fileOf(row);
        if (file != null && await file.exists()) {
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
        // Not asked for by us (we delete the row before cancelling), so the
        // system stopped it: the user can retry.
        await _fail(row, DownloadFailure.unknown);
        await _downloader.forget(id);
    }
  }

  /// Handles a report whose task id is not any row's current one: stops the
  /// transfer if it still runs; a finished file is adopted when the download
  /// has no finished file of its own, otherwise what it left on disk is
  /// removed.
  Future<void> _dropStale(DownloaderUpdate update) async {
    final id = update.taskId;
    final pending =
        update.status == DownloaderStatus.enqueued ||
        update.status == DownloaderStatus.running ||
        update.status == DownloaderStatus.paused;
    if (pending) {
      try {
        await _downloader.cancel(id);
      } catch (_) {}
    } else if (!(update.status == DownloaderStatus.complete &&
        await _adoptStale(id))) {
      await _deleteFilesOfTask(id);
    }
    _percent.remove(id);
    await _downloader.forget(id);
  }

  /// A late "complete" of an earlier attempt: if its file is finished and the
  /// download it belongs to has no finished file, that file becomes the
  /// download (the newer attempt is cancelled). False when nothing was
  /// adopted; the caller then deletes the stale file.
  Future<bool> _adoptStale(String taskId) async {
    if (taskId.length < 32) return false;
    final hash = taskId.substring(0, 32);
    final owner = (await _db.select(_db.downloads).get())
        .where(
          (r) =>
              _owns(r) && downloadKeyHash(Uri.parse(r.feedUrl), r.guid) == hash,
        )
        .firstOrNull;
    if (owner == null || _status(owner) == DownloadStatus.downloaded) {
      return false;
    }
    if (await _adoptIfComplete(owner)) return false; // its own copy is done
    File? stale;
    await for (final entity in Directory(await _dir()).list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (isManagedFileName(name) && taskIdOfFileName(name) == taskId) {
        stale = entity;
      }
    }
    if (stale == null) return false;
    final size = await stale.length();
    if (size <= 0) return false;
    final name = stale.uri.pathSegments.last;
    final oldId = _taskId(owner);
    await (_db.update(_db.downloads)..where(_is(owner))).write(
      DownloadsCompanion(
        localPath: Value(name),
        state: Value(DownloadStatus.downloaded.name),
        bytes: Value(size),
        total: Value(size),
        error: const Value(null),
        completedAt: Value(_clock().toUtc()),
      ),
    );
    _percent.remove(oldId);
    try {
      await _downloader.cancel(oldId);
    } catch (_) {}
    return true;
  }

  /// If the file at the row's destination is there and not empty, the row
  /// becomes downloaded with that file. The engine writes to a temporary file
  /// and moves it to the destination only when the download is complete
  /// (background_downloader 9.6.6: `DownloadTaskRunner.kt` moves `tempFile`
  /// to `destFile` on completion; on iOS `UrlSessionDelegate.swift` moves the
  /// URLSession's `location` to the file URL in `didFinishDownloadingTo`), so
  /// a destination file is a complete copy, possibly of a transfer whose
  /// report was lost. Never overwrites a copy that is already recorded.
  Future<bool> _adoptIfComplete(DownloadRow row) async {
    if (_status(row) == DownloadStatus.downloaded) return false;
    final file = await _fileOf(row);
    if (file == null || !await file.exists()) return false;
    final size = await file.length();
    if (size <= 0) return false;
    _percent.remove(_taskId(row));
    await (_db.update(_db.downloads)..where(_is(row))).write(
      DownloadsCompanion(
        state: Value(DownloadStatus.downloaded.name),
        bytes: Value(size),
        total: Value(size),
        error: const Value(null),
        completedAt: Value(_clock().toUtc()),
      ),
    );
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
    await (_db.update(_db.downloads)..where(_is(row))).write(
      DownloadsCompanion(
        state: Value(DownloadStatus.failed.name),
        error: Value(failure.name),
      ),
    );
    await _unlinkOf(row);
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

  /// The download whose current attempt is [taskId]; null for any other id.
  Future<DownloadRow?> _byTask(String taskId) async {
    final rows = await (_db.select(
      _db.downloads,
    )..where((t) => t.localPath.like('$taskId.%'))).get();
    return rows.where((r) => _taskId(r) == taskId && _owns(r)).firstOrNull;
  }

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
    final file = await _fileOf(row);
    if (file != null && await file.exists()) return file.path;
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
    final fileName = newDownloadFileName(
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
    await _startTransfer(
      row,
      episode.enclosure.url,
      allowMobile: allow,
      renew: false,
    );
  });

  /// Hands the transfer to the downloader; the row becomes queued, or failed
  /// when the downloader cannot schedule it.
  ///
  /// With [renew] this is a new attempt: the row gets a new task id and file
  /// name first (recording the intent), then, with [cancelOld], the earlier
  /// attempt is cancelled, and what it left on disk is removed.
  Future<void> _startTransfer(
    DownloadRow row,
    Uri url, {
    bool? allowMobile,
    bool renew = true,
    bool cancelOld = false,
  }) async {
    if (renew && await _adoptIfComplete(row)) return;
    final oldName = row.localPath;
    final oldId = _taskId(row);
    final name = renew ? nextAttemptFileName(oldName) : oldName;
    final current = row.copyWith(localPath: name);
    _percent.remove(oldId);
    await (_db.update(_db.downloads)..where(_is(row))).write(
      DownloadsCompanion(
        localPath: Value(name),
        state: Value(DownloadStatus.queued.name),
        bytes: const Value(0),
        error: const Value(null),
      ),
    );
    if (renew) {
      if (cancelOld) {
        try {
          await _downloader.cancel(oldId);
        } catch (_) {}
      }
      await _unlinkOf(row, oldName);
    }
    var accepted = false;
    try {
      accepted = await _downloader.enqueue(
        DownloadRequest(
          taskId: _taskId(current),
          url: url,
          fileName: name,
          headers: {'User-Agent': _userAgent},
          requiresWifi: !(allowMobile ?? _allowMobile),
        ),
      );
    } catch (_) {}
    if (!accepted) await _fail(current, DownloadFailure.unknown);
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
    await _removeRows(rows);
  });

  @override
  Future<void> deleteAll() =>
      _run(() async => _removeRows(await _db.select(_db.downloads).get()));

  Future<void> _remove(DownloadRow row) => _removeRows([row]);

  /// Removes downloads. All the rows go first, in one transaction (the whole
  /// selection survives a crash as one decision), then each transfer is
  /// stopped and each file unlinked; start-up reconciliation finishes what a
  /// crash interrupted. [canUnlink] is asked right before a file is unlinked.
  Future<void> _removeRows(
    List<DownloadRow> rows, {
    bool Function(DownloadRow row)? canUnlink,
  }) async {
    if (rows.isEmpty) return;
    await _db.transaction(() async {
      for (final row in rows) {
        await _deleteRow(row);
      }
    });
    for (final row in rows) {
      final id = _taskId(row);
      _percent.remove(id);
      if (_toDownload(row).isActive) {
        try {
          await _downloader.cancel(id);
        } catch (_) {}
      }
      if (canUnlink?.call(row) ?? true) await _unlinkOf(row);
    }
  }

  // --- delete after played (S7) ---

  /// Runs started by [sweepPlayedDownloads].
  @visibleForTesting
  var sweepRuns = 0;

  /// Called in a sweep after a row was removed, right before its file is
  /// unlinked.
  @visibleForTesting
  void Function()? beforeSweepUnlink;

  Completer<void>? _sweepRun;
  var _sweepAgain = false;

  @override
  Future<void> sweepPlayedDownloads() {
    final running = _sweepRun;
    if (running != null) {
      // One more run, whatever the number of triggers meanwhile.
      _sweepAgain = true;
      return running.future;
    }
    final done = Completer<void>();
    _sweepRun = done;
    unawaited(() async {
      try {
        do {
          _sweepAgain = false;
          sweepRuns++;
          try {
            await _run(_sweepOnce);
          } catch (_) {
            // Best effort: the next trigger tries again.
          }
        } while (_sweepAgain && !_disposed);
      } finally {
        _sweepRun = null;
        done.complete();
      }
    }());
    return done.future;
  }

  Future<bool> _deleteAfterPlayed() async =>
      (await _settings.watch().first).deleteAfterPlayed;

  bool _playerHolds(DownloadRow row) {
    try {
      final state = _player?.call()?.state;
      final podcast = state?.podcast;
      final episode = state?.episode;
      return podcast != null &&
          episode != null &&
          episode.guid == row.guid &&
          _key(podcast.feedUrl) == row.feedUrl;
    } catch (_) {
      return false;
    }
  }

  /// Deletes every completed download whose episode was marked played after
  /// the download completed, if the switch is on and the player does not hold
  /// the episode. Everything is checked again for each download right before
  /// it is removed, and the player once more right before its file is
  /// unlinked.
  Future<void> _sweepOnce() async {
    if (!await _deleteAfterPlayed()) return;
    final candidates = await (_db.select(
      _db.downloads,
    )..where((d) => d.state.equals(DownloadStatus.downloaded.name))).get();
    for (final candidate in candidates) {
      if (_disposed || !await _deleteAfterPlayed()) return;
      final row = await _row(Uri.parse(candidate.feedUrl), candidate.guid);
      if (row == null ||
          _status(row) != DownloadStatus.downloaded ||
          row.localPath != candidate.localPath) {
        continue;
      }
      final state =
          await (_db.select(_db.episodeStates)..where(
                (e) => e.feedUrl.equals(row.feedUrl) & e.guid.equals(row.guid),
              ))
              .getSingleOrNull();
      final playedAt = state?.playedAt;
      final completedAt = row.completedAt;
      if (state == null ||
          !state.played ||
          playedAt == null ||
          completedAt == null ||
          completedAt.isAfter(playedAt)) {
        continue;
      }
      if (_playerHolds(row)) continue;
      await _removeRows(
        [row],
        canUnlink: (r) {
          beforeSweepUnlink?.call();
          return !_playerHolds(r);
        },
      );
    }
  }

  /// Deletes the row only.
  Future<void> _deleteRow(DownloadRow row) =>
      (_db.delete(_db.downloads)..where(_is(row))).go();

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
