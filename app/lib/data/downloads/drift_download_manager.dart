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
import '../database/row_mapping.dart';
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
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Downloader _downloader;
  final PlaybackSettingsRepository _settings;
  final String _userAgent;
  final DateTime Function() _clock;

  StreamSubscription<DownloaderUpdate>? _updatesSub;
  Future<void> _tail = Future.value();
  String? _directory;
  var _disposed = false;

  /// Last stored percent per running task, to write progress once a percent.
  final _percent = <String, int>{};

  /// True from [start] until reconciliation is done: engine updates are
  /// buffered in [_live] (latest per task) instead of applied one by one, so
  /// reconciliation can let a live update win over a stored record.
  var _reconciling = false;
  final _live = <String, DownloaderUpdate>{};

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
      for (final r in await _db.select(_db.downloads).get()) ...[
        r.localPath,
        if (r.replacedPath != null) r.replacedPath!,
      ],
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
    // Listen first: the downloader delivers its backlog from start(). Until
    // reconciliation is done the updates are only buffered (see [_live]).
    _reconciling = true;
    _updatesSub = _downloader.updates.listen((update) {
      if (_reconciling) {
        _live[update.taskId] = update;
      } else {
        unawaited(_run(() => _apply(update)).catchError((Object _) {}));
      }
    });
    await _downloader.start();
    await _run(_reconcile);
  }

  /// A fresh attempt for an unfinished download whose transfer is gone; false
  /// when its episode is not stored. The attempt repeats the network policy
  /// the request was made with (kept in the attempt's name), not the current
  /// setting.
  Future<bool> _restart(DownloadRow row) async {
    final url = await _enclosureUrl(row.feedUrl, row.guid);
    if (url == null) return false;
    await _startTransfer(row, url, recover: true);
    return true;
  }

  Future<void> _reconcile() async {
    try {
      await _reconcileRows();
    } finally {
      // What the engine said meanwhile is applied now; the check and the flip
      // happen with no await between them, so no update falls in a gap.
      while (_live.isNotEmpty) {
        final batch = [..._live.values];
        _live.clear();
        for (final update in batch) {
          try {
            await _apply(update);
          } catch (_) {}
        }
      }
      _reconciling = false;
    }
  }

  Future<void> _reconcileRows() async {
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
      } else if (row.replacedPath != null &&
          (_status(row) == DownloadStatus.downloaded ||
              !_owns(row, row.replacedPath))) {
        // A leftover replaced attempt (the download is complete) or a name
        // that is not ours: unlink what we own and clear the fields.
        await _clearReplaced(row, unlink: true);
      } else if (wanted[row.feedUrl] != true) {
        // Only two cases are removed here: a tombstoned podcast (unsubscribed)
        // and a row with no podcast row at all. A completed download of a
        // subscribed podcast is only ever deleted by the user.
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
          final id = _taskId(row);
          // A live update beats a stored record (records carry no HTTP
          // metadata). The snapshot may be older than the transfer's end:
          // read its record again before deciding it is lost, so a download
          // that just completed is not thrown away.
          var task = _live.remove(id) ?? tasks[id];
          task ??= await _downloader.task(id);
          task = _live.remove(id) ?? task;
          if (task == null) {
            // The engine lost it (app killed, data cleared): download again
            // as a fresh attempt. A file at the old destination is never
            // adopted (it may be truncated); it is unlinked after the row has
            // moved to the new attempt.
            if (!await _restart(row)) await _remove(row);
          } else {
            await _apply(task);
          }
      }
    }
    // Transfers that no row wants (a cancel or delete that was interrupted).
    final rowTasks = {
      for (final row in await _db.select(_db.downloads).get()) _taskId(row),
    };
    final replacedIds = {
      for (final row in await _db.select(_db.downloads).get())
        if (row.replacedPath != null) taskIdOfFileName(row.replacedPath!),
    };
    for (final task in await _downloader.tasks()) {
      if (rowTasks.contains(task.taskId)) continue;
      if (replacedIds.contains(task.taskId)) {
        // A replaced attempt of a download: its report may complete it.
        await _apply(_live.remove(task.taskId) ?? task);
        continue;
      }
      await _downloader.cancel(task.taskId);
      await _downloader.forget(task.taskId);
    }
    // Files that no row wants are leftovers; only our own names are touched.
    final keep = {
      for (final row in await _db.select(_db.downloads).get()) ...[
        if (_status(row) != DownloadStatus.failed) row.localPath,
        if (row.replacedPath != null) row.replacedPath!,
      ],
    };
    await for (final entity in Directory(dir).list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (isManagedFileName(name) && !keep.contains(name)) {
        await _deleteFile(entity);
      }
    }
  }

  // --- reports of the engine ---

  Future<void> _apply(DownloaderUpdate update) async {
    if (_disposed) return;
    final row = await _byTask(update.taskId);
    if (row == null) {
      // Not the current attempt of any download. The attempt that recovery
      // replaced is judged on its own; anything else is stale or unwanted and
      // must not touch what is current.
      final owner = await _byReplaced(update.taskId);
      if (owner != null) {
        await _lateReport(update, owner);
      } else {
        await _dropStale(update);
      }
      return;
    }
    final current = _status(row);
    // A finished or failed attempt is over: later reports about it (a replay,
    // a record read after a live update) change nothing.
    if (current == DownloadStatus.downloaded ||
        current == DownloadStatus.failed) {
      return;
    }
    final id = _taskId(row);
    switch (update.status) {
      case DownloaderStatus.enqueued:
        // Only what the engine says: it does not say why a task has not
        // started (a free slot, the network), so this is just "queued".
        await _setState(row, DownloadStatus.queued);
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
        final size = file != null && await file.exists()
            ? await file.length()
            : null;
        if (size != null && _isIncomplete(size, row.total, update)) {
          // A truncated, empty or partial-response copy is never "downloaded".
          await _fail(row, DownloadFailure.incomplete);
        } else if (size != null) {
          await (_db.update(_db.downloads)..where(_is(row))).write(
            DownloadsCompanion(
              state: Value(DownloadStatus.downloaded.name),
              bytes: Value(size),
              total: Value(size),
              error: const Value(null),
              completedAt: Value(_clock().toUtc()),
              replacedPath: const Value(null),
              replacedTotal: const Value(null),
            ),
          );
          // This attempt is the copy; a replaced attempt's file is redundant.
          final older = row.replacedPath;
          if (older != null) await _unlinkOf(row, older);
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
  /// transfer if it still runs and removes the file it left, if no row
  /// claims it. A late completion is never adopted: nobody asked for it.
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
    } else {
      await _deleteFilesOfTask(id);
    }
    _percent.remove(id);
    await _downloader.forget(id);
  }

  /// Whether a finished file is not a whole download: it is empty, shorter
  /// than the expected size (when one is known), or the answer to a ranged
  /// request that does not hold the whole resource. With no expected size and
  /// no response information the file is accepted.
  static bool _isIncomplete(int size, int? expected, DownloaderUpdate update) {
    if (size <= 0) return true;
    if (expected != null && expected > 0 && size < expected) return true;
    if (update.httpStatus == 206) {
      // A partial response is a whole file only if its Content-Range says so:
      // `bytes a-b/total` with a <= b, b the last byte (total - 1) and total
      // equal to the file's size. a is 0 for an initial download and may be
      // larger for a resumed one, whose file then holds the merged resource.
      final match = RegExp(
        r'^bytes\s+(\d+)-(\d+)/(\d+)$',
        caseSensitive: false,
      ).firstMatch((update.contentRange ?? '').trim());
      if (match == null) return true;
      final first = int.tryParse(match.group(1)!);
      final last = int.tryParse(match.group(2)!);
      final total = int.tryParse(match.group(3)!);
      if (first == null || last == null || total == null) return true;
      return !(first <= last && last == total - 1 && total == size);
    }
    return false;
  }

  /// The download whose replaced attempt (see `replacedPath`) is [taskId].
  Future<DownloadRow?> _byReplaced(String taskId) async {
    final rows = await (_db.select(
      _db.downloads,
    )..where((t) => t.replacedPath.like('$taskId.%'))).get();
    return rows
        .where(
          (r) =>
              r.replacedPath != null &&
              taskIdOfFileName(r.replacedPath!) == taskId &&
              _owns(r) &&
              _owns(r, r.replacedPath),
        )
        .firstOrNull;
  }

  /// Clears the replaced-attempt fields of [row], unlinking that attempt's
  /// file (ownership-checked) when [unlink] is set.
  Future<void> _clearReplaced(DownloadRow row, {required bool unlink}) async {
    final name = row.replacedPath;
    await (_db.update(_db.downloads)..where(_is(row))).write(
      const DownloadsCompanion(
        replacedPath: Value(null),
        replacedTotal: Value(null),
      ),
    );
    if (unlink && name != null) await _unlinkOf(row, name);
  }

  /// A report about the attempt that start-up recovery replaced (stored in
  /// the row). A completion whose file is whole, judged against the size
  /// expected when it was replaced, becomes the download: the replacement
  /// attempt is cancelled and its file unlinked. Anything else removes the
  /// replaced attempt's own file and leaves the replacement running.
  Future<void> _lateReport(DownloaderUpdate update, DownloadRow row) async {
    final id = update.taskId;
    final name = row.replacedPath!;
    final pending =
        update.status == DownloaderStatus.enqueued ||
        update.status == DownloaderStatus.running ||
        update.status == DownloaderStatus.paused;
    if (pending) {
      // Still alive after all: the replacement makes it redundant.
      try {
        await _downloader.cancel(id);
      } catch (_) {}
      await _clearReplaced(row, unlink: true);
      return;
    }
    _percent.remove(id);
    if (update.status == DownloaderStatus.complete &&
        _status(row) != DownloadStatus.downloaded) {
      final file = File('${await _dir()}/$name');
      final size = await file.exists() ? await file.length() : null;
      if (size != null && !_isIncomplete(size, row.replacedTotal, update)) {
        final replacementId = _taskId(row);
        final replacementName = row.localPath;
        await (_db.update(_db.downloads)..where(_is(row))).write(
          DownloadsCompanion(
            localPath: Value(name),
            state: Value(DownloadStatus.downloaded.name),
            bytes: Value(size),
            total: Value(size),
            error: const Value(null),
            completedAt: Value(_clock().toUtc()),
            replacedPath: const Value(null),
            replacedTotal: const Value(null),
          ),
        );
        _percent.remove(replacementId);
        try {
          await _downloader.cancel(replacementId);
        } catch (_) {}
        await _unlinkOf(row, replacementName);
        await _downloader.forget(id);
        return;
      }
    }
    await _clearReplaced(row, unlink: true);
    await _downloader.forget(id);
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
    final wifiOnly = !(await _settings.watch().first).allowMobileData;
    final fileName = newDownloadFileName(
      podcast.feedUrl,
      episode.guid,
      episode.enclosure.url,
      episode.enclosure.mimeType,
      wifiOnly: wifiOnly,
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
    // The episode row goes in the same transaction: a refresh may have
    // dropped it since the screen's snapshot was taken, and a downloaded
    // episode must always have a stored row to play from (a refresh keeps the
    // rows of episodes that have a download). An existing row is left alone.
    await _db.transaction(() async {
      final stored =
          await (_db.select(_db.episodes)..where(
                (e) => e.feedUrl.equals(feed) & e.guid.equals(episode.guid),
              ))
              .getSingleOrNull();
      if (stored == null) {
        final last = _db.episodes.feedIndex.max();
        final query = _db.selectOnly(_db.episodes)
          ..addColumns([last])
          ..where(_db.episodes.feedUrl.equals(feed));
        final highest = (await query.getSingle()).read(last);
        await _db
            .into(_db.episodes)
            .insert(episodeToCompanion(feed, (highest ?? -1) + 1, episode));
      }
      await _db.into(_db.downloads).insertOnConflictUpdate(row);
    });
    await _startTransfer(row, episode.enclosure.url, renew: false);
  });

  /// Hands the transfer to the downloader; the row becomes queued, or failed
  /// when the downloader cannot schedule it.
  ///
  /// With [renew] this is a new attempt: the row gets a new task id and file
  /// name first (recording the intent), then what the earlier attempt left at
  /// its destination is unlinked (ownership-checked).
  Future<void> _startTransfer(
    DownloadRow row,
    Uri url, {
    bool? wifiOnly,
    bool renew = true,
    bool recover = false,
  }) async {
    final oldName = row.localPath;
    final oldId = _taskId(row);
    // The policy of the request: the attempt's own, unless the caller (a
    // user-initiated retry) says otherwise.
    final policy = wifiOnly ?? wifiOnlyOfFileName(oldName);
    final name = renew
        ? nextAttemptFileName(oldName, wifiOnly: policy)
        : oldName;
    final current = row.copyWith(localPath: name);
    _percent.remove(oldId);
    await (_db.update(_db.downloads)..where(_is(row))).write(
      DownloadsCompanion(
        localPath: Value(name),
        state: Value(DownloadStatus.queued.name),
        bytes: const Value(0),
        error: const Value(null),
        // Recovery keeps the attempt it replaces, with the size it expected,
        // in the same write: a completion of it may still arrive, in this run
        // or after any relaunch.
        replacedPath: recover ? Value(oldName) : const Value.absent(),
        replacedTotal: recover ? Value(row.total) : const Value.absent(),
      ),
    );
    if (renew) {
      if (recover) {
        // Only the newest replaced attempt is kept: an older one had its
        // chance.
        final older = row.replacedPath;
        if (older != null) await _unlinkOf(row, older);
      } else {
        await _unlinkOf(row, oldName);
      }
      // The engine's record of the lost attempt is of no use any more.
      try {
        await _downloader.forget(oldId);
      } catch (_) {}
    }
    var accepted = false;
    try {
      accepted = await _downloader.enqueue(
        DownloadRequest(
          taskId: _taskId(current),
          url: url,
          fileName: name,
          headers: {'User-Agent': _userAgent},
          requiresWifi: policy,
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
    // A user-initiated retry follows the current setting, not the policy of
    // the attempt that failed.
    final wifiOnly = !(await _settings.watch().first).allowMobileData;
    await _startTransfer(row, url, wifiOnly: wifiOnly);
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
  /// crash interrupted.
  Future<void> _removeRows(List<DownloadRow> rows) async {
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
      await _unlinkOf(row);
      final replaced = row.replacedPath;
      if (replaced != null) await _unlinkOf(row, replaced);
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
    await idle;
    await _downloader.dispose();
  }
}
