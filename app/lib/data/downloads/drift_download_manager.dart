import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../domain/download.dart';
import '../../domain/download_manager.dart';
import '../../domain/download_pins.dart';
import '../../domain/episode_state_repository.dart' show EpisodeRef;
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/episode_companions.dart';
import '../../domain/podcast_download_settings.dart'
    show defaultKeepLimit, keepLimitOptions;
import '../../domain/downloader.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../database/app_database.dart';
import '../database/drift_playback_settings_repository.dart';
import '../database/drift_smart_list_repository.dart';
import '../database/episode_search_index.dart';
import '../database/row_mapping.dart';
import '../database/smart_list_automation_data.dart';
import '../database/transcript_search_index.dart';
import 'deletion_rules.dart';
import 'download_naming.dart';

/// [DownloadManager] on the `downloads` table, over a [Downloader].
///
/// The table is the record of what the user asked for and of what is on the
/// device; the [Downloader] only moves bytes. Every change goes through one
/// queue, so reports of the engine, user commands and the start-up
/// reconciliation never interleave. Files live in [Downloader.directory],
/// named by [newDownloadFileName]; the table stores that name, not a path.
///
/// The lifecycle fails closed: a download is `downloaded` only on a live
/// completion report from the engine that carries HTTP metadata and passes
/// the checks of [_isIncomplete]. Nothing is recovered, adopted or inferred
/// from stored engine records: at start-up every unfinished row without a
/// live engine task is `failed` as interrupted and the user retries.
///
/// Every attempt to download an episode has its own task id and file name
/// (the row holds the current one), so a report of an earlier attempt is
/// recognized by its id and never touches the current one. Intent is persisted
/// before anything native or on disk is touched: removing a download deletes
/// the row first, then cancels the transfer and unlinks the file. Files are
/// only unlinked by names that pass [isManagedFileName] and belong to the row.
///
/// Companion files (chapters, later transcripts: [EpisodeCompanionStore]) are
/// kept in `<downloads>/companions/`, named from the episode alone
/// ([companionFileName]). They are written only for a row that is
/// `downloaded`, through the same queue as every change, so they can never
/// change what counts as downloaded; they are unlinked wherever the audio file
/// is (every path that removes a row), and start-up deletes the ones no
/// downloaded row owns.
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
  StreamSubscription<PlaybackSettings>? _settingsSub;
  bool? _allowMobile;
  Future<void> _tail = Future.value();
  String? _directory;
  var _disposed = false;
  final _pins = DownloadPins();

  /// Whether each live attempt (by task id) was requested Wi-Fi only. In
  /// memory: an unfinished row is "interrupted" after a restart anyway.
  final _wifiOnly = <String, bool>{};

  /// Episodes (normalized feed URL, GUID) whose download was requested only
  /// to transcribe them (see [enqueue]). In memory: after a restart the
  /// download is a normal one.
  final _temporary = <(String, String)>{};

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

  /// Whether [path] (the companions directory) is not a link and not a file:
  /// either a real directory or not there yet. A link is never followed, so a
  /// planted one cannot make the manager read, write or delete elsewhere.
  static bool _notLinked(String path) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    return type == FileSystemEntityType.directory ||
        type == FileSystemEntityType.notFound;
  }

  /// Unlinks every companion file (and unfinished temporary write) of the
  /// episode of [row]. The names come from the row's feed URL and GUID alone.
  Future<void> _unlinkCompanions(DownloadRow row) async {
    final feed = Uri.tryParse(row.feedUrl);
    if (feed == null) return;
    final dir = '${await _dir()}/$companionDirectoryName';
    if (!_notLinked(dir)) return;
    for (final kind in CompanionKind.values) {
      final name = companionFileName(feed, row.guid, kind);
      await _deleteFile(File('$dir/$name'));
      await _deleteFile(File('$dir/$name.tmp'));
    }
  }

  /// Deletes the app-owned companion files (and unfinished temporary writes of
  /// them, see [isCompanionFileName]) in the companions directory that no
  /// downloaded row owns. Anything else in there (other names, folders,
  /// links) is not ours and is never touched, and links are never followed.
  Future<void> _sweepCompanions() async {
    final directory = Directory('${await _dir()}/$companionDirectoryName');
    // Only a real directory is swept (not a link to one, nor a file).
    if (FileSystemEntity.typeSync(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    final keep = <String>{};
    for (final row in await _db.select(_db.downloads).get()) {
      final feed = Uri.tryParse(row.feedUrl);
      if (feed == null || _status(row) != DownloadStatus.downloaded) continue;
      for (final kind in CompanionKind.values) {
        keep.add(companionFileName(feed, row.guid, kind));
      }
    }
    await for (final entity in directory.list(followLinks: false)) {
      // A link is a Link here (not a File), so it is skipped.
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (isCompanionFileName(name) && !keep.contains(name)) {
        await _deleteFile(entity);
      }
    }
  }

  static String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  static String _taskId(DownloadRow row) => taskIdOfFileName(row.localPath);

  static DownloadStatus _status(DownloadRow row) =>
      DownloadStatus.values.asNameMap()[row.state] ?? DownloadStatus.failed;

  EpisodeDownload _toDownload(DownloadRow row) => EpisodeDownload(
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
    wifiOnly: _wifiOnly[_taskId(row)] ?? false,
    auto: row.auto,
    attemptId: _taskId(row),
  );

  // --- start and reconcile ---

  @override
  Future<void> start() async {
    if (_updatesSub != null) return;
    // Listen first: the downloader delivers what ended while the app was away
    // from start(); those are live reports too.
    _updatesSub = _downloader.updates.listen(
      (update) =>
          unawaited(_run(() => _apply(update)).catchError((Object _) {})),
    );
    await _downloader.start();
    await _run(_reconcile);
    // Disposed while starting: subscribing now would outlive the manager and
    // read a database that may already be closed.
    if (_disposed) return;
    // Turning "Download using mobile data" on frees the attempts that were
    // waiting for Wi-Fi. The value at start is only remembered.
    _settingsSub = _settings.watch().listen(
      (s) {
        final was = _allowMobile;
        _allowMobile = s.allowMobileData;
        if (was == false && s.allowMobileData) {
          unawaited(_run(_allowWaitingOverMobile).catchError((Object _) {}));
        }
      },
      // A settings read can fail (e.g. the database closed during shutdown);
      // the switch keeps its last known value.
      onError: (Object _) {},
    );
  }

  /// Re-requests every queued or paused attempt that was requested Wi-Fi only,
  /// with mobile data allowed (the replace path of [downloadOverMobile]).
  /// Running attempts, finished and failed rows are not touched.
  Future<void> _allowWaitingOverMobile() async {
    if (_disposed) return;
    for (final row in await _db.select(_db.downloads).get()) {
      final status = _status(row);
      if (status != DownloadStatus.queued && status != DownloadStatus.paused) {
        continue;
      }
      if (_wifiOnly[_taskId(row)] != true) continue;
      // Automatic downloads stay Wi-Fi only (S11): the switch is about what
      // the user asks for. A single automatic download can still be sent over
      // mobile data by the user (downloadOverMobile).
      if (row.auto) continue;
      await _replaceOverMobile(row);
    }
  }

  Future<void> _replaceOverMobile(DownloadRow row) async {
    final url = await _enclosureUrl(row.feedUrl, row.guid);
    if (url == null) return;
    // The row moves to the new attempt first (intent), then the waiting one
    // is cancelled; a late report of it is stale and dropped.
    await _startTransfer(row, url, wifiOnly: false, cancelOld: true);
  }

  Future<void> _reconcile() async {
    final dir = await _dir();
    // Live tasks only (the adapter drops records of killed or finished ones).
    final tasks = {for (final t in await _downloader.tasks()) t.taskId: t};
    final wanted = {
      for (final p in await _db.select(_db.podcasts).get())
        p.feedUrl: !p.removed,
    };
    final unwanted = <DownloadRow>[];
    for (final row in await _db.select(_db.downloads).get()) {
      if (!_owns(row)) {
        // Not a name this download owns: nothing to unlink, nothing to trust.
        await _deleteRow(row);
        await _unlinkCompanions(row);
      } else if (wanted[row.feedUrl] != true) {
        // An unsubscribe that was interrupted before cleaning up: the podcast
        // is tombstoned or has no podcast row. A completed download of a
        // subscribed podcast is only ever deleted by the user.
        unwanted.add(row);
      }
    }
    await _removeRows(unwanted);
    for (final row in await _db.select(_db.downloads).get()) {
      switch (_status(row)) {
        case DownloadStatus.downloaded:
          if (!await File('$dir/${row.localPath}').exists()) {
            await _deleteRow(row);
            await _unlinkCompanions(row);
          }
        case DownloadStatus.failed:
          break;
        case DownloadStatus.queued ||
            DownloadStatus.downloading ||
            DownloadStatus.paused:
          final task = tasks[_taskId(row)];
          final alive =
              task != null &&
              (task.status == DownloaderStatus.enqueued ||
                  task.status == DownloaderStatus.running ||
                  task.status == DownloaderStatus.paused);
          if (alive) {
            // Still going: tracked normally from its live reports.
            await _apply(task);
          } else {
            // Nothing observed it end: a stored record of a completion proves
            // nothing (no HTTP metadata), so it is treated like any other
            // interruption. No recovery, no adoption: the user retries.
            await _interrupt(row);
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
    await _sweepCompanions();
  }

  /// Marks an unfinished download as interrupted: failed, its attempt file (if
  /// any) unlinked through the ownership check, the engine's record forgotten.
  Future<void> _interrupt(DownloadRow row) async {
    await _fail(row, DownloadFailure.interrupted);
    try {
      await _downloader.forget(_taskId(row));
    } catch (_) {}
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
    // A finished or failed attempt is over: later reports about it change
    // nothing.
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
        if (size == null || _isIncomplete(size, row.total, update)) {
          // No file, or a truncated, empty or partial-response one, is never
          // "downloaded".
          await _fail(row, DownloadFailure.incomplete);
        } else {
          await (_db.update(_db.downloads)..where(_is(row))).write(
            DownloadsCompanion(
              state: Value(DownloadStatus.downloaded.name),
              bytes: Value(size),
              total: Value(size),
              error: const Value(null),
              completedAt: Value(_clock().toUtc()),
            ),
          );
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

  /// Whether a finished file is not provably a whole download. Only the
  /// engine's final response can prove it, so no response information (no
  /// status) is "incomplete". Empty is incomplete. A 200 must be exactly the
  /// response's Content-Length long when that is present and numeric; else it
  /// must hold at least the expected size when one is known (the engine's, else
  /// the enclosure's declared length when positive). A 206 must be exactly
  /// `bytes a-(total-1)/total` with 0 <= a <= total-1 and total equal to the
  /// file's size: a is 0 for an initial download and larger for one the engine
  /// resumed (Android pauses and resumes past WorkManager's 9-minute limit)
  /// and merged into a whole file. Anything else (a slice, an inverted or
  /// out-of-range or non-numeric or `*` range, a file whose size is not the
  /// total) is a partial response. Any other status is not trusted.
  static bool _isIncomplete(int size, int? expected, DownloaderUpdate update) {
    if (size <= 0) return true;
    switch (update.httpStatus) {
      case 200:
        // The response's own Content-Length is the best proof there is: the
        // file must be exactly that long. Without a usable one, fall back to
        // the expected size, when known.
        final length = update.contentLength;
        if (length != null) return size != length;
        return expected != null && expected > 0 && size < expected;
      case 206:
        final match = RegExp(
          r'^bytes\s+(\d+)-(\d+)/(\d+)$',
          caseSensitive: false,
        ).firstMatch((update.contentRange ?? '').trim());
        if (match == null) return true;
        final first = int.tryParse(match.group(1)!);
        final last = int.tryParse(match.group(2)!);
        final total = int.tryParse(match.group(3)!);
        if (first == null || last == null || total == null) return true;
        return !(first >= 0 &&
            first <= last &&
            last == total - 1 &&
            total == size);
      default:
        return true;
    }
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
    await _unlinkCompanions(row);
    return null;
  });

  // --- companion files ---

  @override
  Future<Uint8List?> readCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
  ) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row == null || _status(row) != DownloadStatus.downloaded) return null;
    if (!_owns(row)) return null;
    final name = companionFileName(feedUrl, guid, kind);
    final file = File('${await _dir()}/$companionDirectoryName/$name');
    try {
      if (!_notLinked(file.parent.path) ||
          !await file.exists() ||
          await file.length() > kind.maxBytes) {
        return null;
      }
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  });

  @override
  Future<bool> saveCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
    List<int> bytes,
  ) => _run(() async {
    if (bytes.isEmpty || bytes.length > kind.maxBytes) return false;
    // Only a download that already passed every completion check has a
    // companion; the queue orders this after any delete that came first.
    final row = await _row(feedUrl, guid);
    if (row == null || _status(row) != DownloadStatus.downloaded) return false;
    if (!_owns(row)) return false;
    final directory = Directory('${await _dir()}/$companionDirectoryName');
    final name = companionFileName(feedUrl, guid, kind);
    final temp = File('${directory.path}/$name.tmp');
    if (!_notLinked(directory.path)) return false;
    try {
      await directory.create(recursive: true);
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename('${directory.path}/$name');
      return true;
    } on FileSystemException {
      await _deleteFile(temp);
      return false;
    }
  });

  @override
  Future<void> deleteCompanion(Uri feedUrl, String guid, CompanionKind kind) =>
      _run(() async {
        final dir = '${await _dir()}/$companionDirectoryName';
        if (!_notLinked(dir)) return;
        final name = companionFileName(feedUrl, guid, kind);
        await _deleteFile(File('$dir/$name'));
        await _deleteFile(File('$dir/$name.tmp'));
      });

  // --- commands ---

  @override
  Future<void> enqueue(
    Podcast podcast,
    Episode episode, {
    bool auto = false,
    bool temporary = false,
    AutoEnqueueGuard? guard,
  }) => _run(() async {
    // A file of My files is already on the device and its URL is no address.
    if (isLocalFeedUrl(podcast.feedUrl)) return;
    final feed = _key(podcast.feedUrl);
    // The user asking for an episode the queue downloaded keeps it.
    if (!temporary) _temporary.remove((feed, episode.guid));
    // Manual: an existing row that is not failed means nothing to do (a
    // failed one starts again). Automatic: decided in the transaction below.
    final existing = auto ? null : await _row(podcast.feedUrl, episode.guid);
    if (existing != null && _status(existing) != DownloadStatus.failed) return;
    // Automatic downloads are always Wi-Fi only (S11); manual ones follow the
    // mobile data setting.
    final wifiOnly = auto || !(await _settings.watch().first).allowMobileData;
    final fileName = newDownloadFileName(
      podcast.feedUrl,
      episode.guid,
      episode.enclosure.url,
      episode.enclosure.mimeType,
    );
    // Recorded before the row exists, so no emission shows the row without it.
    _wifiOnly[taskIdOfFileName(fileName)] = wifiOnly;
    final row = DownloadRow(
      feedUrl: feed,
      guid: episode.guid,
      localPath: fileName,
      bytes: 0,
      total: episode.enclosure.lengthBytes,
      state: DownloadStatus.queued.name,
      createdAt: _clock().toUtc(),
      auto: auto,
    );
    // The episode row goes in the same transaction: a refresh may have
    // dropped it since the screen's snapshot was taken, and a downloaded
    // episode must always have a stored row to play from (a refresh keeps the
    // rows of episodes that have a download). An existing row is left alone.
    final written = await _db
        .transaction(() async {
          if (auto && !await _mayAccept(feed, episode.guid, guard)) {
            return false;
          }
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
            await _db.reindexEpisode(feed, episode.guid);
          }
          await _db.into(_db.downloads).insertOnConflictUpdate(row);
          if (auto && guard != null) {
            if (guard.smartListId == null) {
              // Accepted and decided together: whatever happens to the
              // download later, the episode is not requested again.
              await _db
                  .into(_db.autoDownloadDecisions)
                  .insert(
                    AutoDownloadDecisionsCompanion.insert(
                      feedUrl: feed,
                      guid: episode.guid,
                      decidedAt: _clock().toUtc(),
                    ),
                    mode: InsertMode.insertOrIgnore,
                  );
            } else {
              // Lists do not use the podcast decisions. This only remembers
              // that a list made the download, for its cleanup (the row is
              // automatic like a podcast's).
              await _db
                  .into(_db.settings)
                  .insertOnConflictUpdate(
                    SettingRow(
                      key: _listMarkerKey(feed, episode.guid),
                      value: guard.smartListId!,
                    ),
                  );
            }
            // Sampled again after the last read and write: an app that went to
            // the background while this transaction ran rolls both rows back.
            if (!guard.isForeground()) throw const _NotAccepted();
          }
          return true;
        })
        .catchError((Object _) => false, test: (e) => e is _NotAccepted);
    if (!written) {
      _wifiOnly.remove(taskIdOfFileName(fileName));
      return;
    }
    if (temporary) _temporary.add((feed, episode.guid));
    await _startTransfer(
      row,
      episode.enclosure.url,
      wifiOnly: wifiOnly,
      renew: false,
    );
  });

  /// Whether an automatic request may be accepted now, from reads inside the
  /// caller's transaction: no download row of any state, the podcast is
  /// subscribed and, with a [guard], auto-download is on in the same
  /// generation, the episode is unplayed and undecided, and (read last, and
  /// synchronously) the app is in the foreground.
  Future<bool> _mayAccept(
    String feed,
    String guid,
    AutoEnqueueGuard? guard,
  ) async {
    if (await _row(Uri.parse(feed), guid) != null) return false;
    final owner = await (_db.select(
      _db.podcasts,
    )..where((p) => p.feedUrl.equals(feed))).getSingleOrNull();
    if (owner == null || owner.removed) return false;
    if (guard == null) return true;
    if (guard.smartListId != null) return _listMayAccept(feed, guid, guard);
    final settings = await (_db.select(
      _db.podcastDownloadSettings,
    )..where((s) => s.feedUrl.equals(feed))).getSingleOrNull();
    if (settings == null ||
        !settings.autoDownload ||
        settings.generation != guard.generation) {
      return false;
    }
    final state =
        await (_db.select(_db.episodeStates)
              ..where((s) => s.feedUrl.equals(feed) & s.guid.equals(guid)))
            .getSingleOrNull();
    if (state?.played == true) return false;
    final archive =
        await (_db.select(_db.episodeArchive)
              ..where((a) => a.feedUrl.equals(feed) & a.guid.equals(guid)))
            .getSingleOrNull();
    if (archive?.archived == true) return false;
    final decided =
        await (_db.select(_db.autoDownloadDecisions)
              ..where((d) => d.feedUrl.equals(feed) & d.guid.equals(guid)))
            .getSingleOrNull();
    if (decided != null) return false;
    return guard.isForeground();
  }

  /// The smart list variant of [_mayAccept] (the download row and the
  /// subscription are already checked): the episode is one of the picks the
  /// caller's pass evaluated (once, not per request), the user has not deleted
  /// it, the list still exists with auto-download on, the episode is still
  /// unplayed and not archived, and the app is in the foreground.
  Future<bool> _listMayAccept(
    String feed,
    String guid,
    AutoEnqueueGuard guard,
  ) async {
    if (!(guard.picks?.contains(EpisodeRef(Uri.parse(feed), guid)) ?? false)) {
      return false;
    }
    final deleted =
        await (_db.select(_db.settings)
              ..where((s) => s.key.equals(_userDeletedKey(feed, guid))))
            .getSingleOrNull();
    if (deleted != null) return false;
    final row = await (_db.select(
      _db.smartLists,
    )..where((l) => l.id.equals(guard.smartListId!))).getSingleOrNull();
    final list = row == null ? null : DriftSmartListRepository.fromRow(row);
    if (list == null || list.removed || !list.definition.autoDownload) {
      return false;
    }
    final state =
        await (_db.select(_db.episodeStates)
              ..where((s) => s.feedUrl.equals(feed) & s.guid.equals(guid)))
            .getSingleOrNull();
    if (state?.played == true) return false;
    final archive =
        await (_db.select(_db.episodeArchive)
              ..where((a) => a.feedUrl.equals(feed) & a.guid.equals(guid)))
            .getSingleOrNull();
    if (archive?.archived == true) return false;
    return guard.isForeground();
  }

  /// The episodes kept by the smart lists with auto-download on, as stored
  /// now: their picks, plus every list-origin download of an archived episode
  /// (archiving never removes a download).
  Future<Set<EpisodeRef>> _listKept() async {
    final data = await loadSmartListAutomationData(
      _db,
      onlyIf: (l) => l.definition.autoDownload,
    );
    final kept = data.keptRefs(_clock().toUtc());
    const prefix = 'list_download\n';
    final marked = {
      for (final s in await (_db.select(
        _db.settings,
      )..where((s) => s.key.like('$prefix%'))).get())
        s.key.substring(prefix.length),
    };
    if (marked.isEmpty) return kept;
    for (final a in await (_db.select(
      _db.episodeArchive,
    )..where((a) => a.archived.equals(true))).get()) {
      if (marked.contains(
        '${normalizeFeedUrl(Uri.parse(a.feedUrl))}\n${a.guid}',
      )) {
        kept.add(EpisodeRef(Uri.parse(a.feedUrl), a.guid));
      }
    }
    return kept;
  }

  static String _listMarkerKey(String feed, String guid) =>
      'list_download\n$feed\n$guid';

  /// Set when the user deletes a download (not by an automatic deletion): a
  /// smart list never picks that episode again.
  static String _userDeletedKey(String feed, String guid) =>
      'list_deleted\n$feed\n$guid';

  /// Hands the transfer to the downloader; the row becomes queued, or failed
  /// when the downloader cannot schedule it. [wifiOnly] is the network policy
  /// of this request.
  ///
  /// With [renew] this is a new attempt: the row gets a new task id and file
  /// name first (recording the intent), then what the earlier attempt left at
  /// its destination is unlinked (ownership-checked) and its engine record
  /// forgotten.
  Future<void> _startTransfer(
    DownloadRow row,
    Uri url, {
    required bool wifiOnly,
    bool renew = true,
    bool cancelOld = false,
  }) async {
    final oldName = row.localPath;
    final oldId = _taskId(row);
    final name = renew ? nextAttemptFileName(oldName) : oldName;
    final current = row.copyWith(localPath: name);
    _percent.remove(oldId);
    _wifiOnly[_taskId(current)] = wifiOnly;
    if (renew) _wifiOnly.remove(oldId);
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
          requiresWifi: wifiOnly,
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
    // A retry is a new request: it follows the current setting.
    final wifiOnly = !(await _settings.watch().first).allowMobileData;
    await _startTransfer(row, url, wifiOnly: wifiOnly);
  });

  @override
  Future<void> downloadOverMobile(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row == null) return;
    final status = _status(row);
    if (status != DownloadStatus.queued && status != DownloadStatus.paused) {
      return;
    }
    await _replaceOverMobile(row);
  });

  @override
  bool pin(Uri feedUrl, String guid) {
    _pins.pin(feedUrl, guid);
    return true;
  }

  @override
  void unpin(Uri feedUrl, String guid) {
    final waiting = _pins.unpin(feedUrl, guid);
    if (waiting.isEmpty) return;
    unawaited(
      _run(() => _deleteAutomatically(feedUrl, guid, waiting))
          .catchError((Object _) {}),
    );
  }

  @override
  Future<void> deleteAutomatically(
    Uri feedUrl,
    String guid, {
    required String attemptId,
    required DeletionReason reason,
  }) => _run(() => _deleteAutomatically(feedUrl, guid, {(attemptId, reason)}));

  /// Decides in one transaction: reads the row, evaluates every reason on
  /// what it reads, checks the pin as the last synchronous step before the
  /// DELETE, then (after the commit) cancels and unlinks. The reasons that
  /// hold stay pending when the episode is pinned.
  Future<void> _deleteAutomatically(
    Uri feedUrl,
    String guid,
    Set<(String, DeletionReason)> reasons,
  ) async {
    final feed = _key(feedUrl);
    final removed = await _db.transaction(() async {
      final row = await _row(feedUrl, guid);
      if (row == null) return null;
      final attempt = _taskId(row);
      final live = <(String, DeletionReason)>{};
      // The lists' kept set is computed once for this decision.
      Set<EpisodeRef>? keptCache;
      Future<Set<EpisodeRef>> kept() async => keptCache ??= await _listKept();
      for (final (id, reason) in reasons) {
        if (id == attempt && await _holds(reason, row, feed, kept)) {
          live.add((id, reason));
        }
      }
      if (live.isEmpty) return null;
      // Last synchronous step before the DELETE. A pin that comes later waits
      // for this transaction in the same queue (see the interface doc).
      if (_pins.isPinned(feedUrl, guid)) {
        _pins.defer(feedUrl, guid, live);
        return null;
      }
      await _deleteRow(row);
      return row;
    });
    if (removed != null) await _release(removed);
  }

  /// Whether [reason] holds for [row] on what is stored now.
  Future<bool> _holds(
    DeletionReason reason,
    DownloadRow row,
    String feed,
    Future<Set<EpisodeRef>> Function() kept,
  ) {
    switch (reason) {
      case DeletionReason.afterListening:
        return _afterListeningHolds(row, feed);
      case DeletionReason.keepLimit:
        return _keepLimitHolds(row, feed, kept);
      case DeletionReason.listCleanup:
        return _listCleanupHolds(row, feed, kept);
    }
  }

  Future<bool> _listCleanupHolds(
    DownloadRow row,
    String feed,
    Future<Set<EpisodeRef>> Function() kept,
  ) async {
    if (!row.auto) return false;
    final marker =
        await (_db.select(_db.settings)
              ..where((s) => s.key.equals(_listMarkerKey(feed, row.guid))))
            .getSingleOrNull();
    if (marker == null) return false;
    if ((await kept()).contains(EpisodeRef(Uri.parse(feed), row.guid))) {
      return false;
    }
    final podcast = await (_db.select(
      _db.podcastDownloadSettings,
    )..where((s) => s.feedUrl.equals(feed))).getSingleOrNull();
    // Kept by the podcast's own rule while it is on and within its limit.
    if (podcast?.autoDownload == true &&
        !await _keepLimitHolds(row, feed, kept)) {
      return false;
    }
    return true;
  }

  Future<bool> _afterListeningHolds(DownloadRow row, String feed) async {
    final setting =
        await (_db.select(_db.settings)..where(
              (s) => s.key.equals(
                DriftPlaybackSettingsRepository.deleteAfterListeningKey,
              ),
            ))
            .getSingleOrNull();
    if (setting?.value == 'false') return false;
    final state =
        await (_db.select(_db.episodeStates)
              ..where((s) => s.feedUrl.equals(feed) & s.guid.equals(row.guid)))
            .getSingleOrNull();
    return state?.played == true;
  }

  Future<bool> _keepLimitHolds(
    DownloadRow row,
    String feed,
    Future<Set<EpisodeRef>> Function() keptOf,
  ) async {
    if (!row.auto) return false;
    // What a smart list keeps is not this limit's to delete, and does not
    // count against it.
    final kept = await keptOf();
    final ref = EpisodeRef(Uri.parse(feed), row.guid);
    if (kept.contains(ref)) return false;
    final auto = [
      for (final d in await (_db.select(
        _db.downloads,
      )..where((d) => d.feedUrl.equals(feed) & d.auto.equals(true))).get())
        if (!kept.contains(EpisodeRef(Uri.parse(feed), d.guid))) d,
    ];
    final settings = await (_db.select(
      _db.podcastDownloadSettings,
    )..where((s) => s.feedUrl.equals(feed))).getSingleOrNull();
    final limit =
        settings != null && keepLimitOptions.contains(settings.keepLimit)
        ? settings.keepLimit
        : defaultKeepLimit;
    final published = {
      for (final e in await (_db.select(
        _db.episodes,
      )..where((e) => e.feedUrl.equals(feed))).get())
        e.guid: e.publishedAt,
    };
    return keepLimitExcess(
      autoDownloads: [for (final d in auto) (d.guid, d.createdAt)],
      published: published,
      limit: limit,
    ).contains(row.guid);
  }

  /// After the row is gone and committed: stop its transfer and unlink.
  Future<void> _release(DownloadRow row) async {
    final id = _taskId(row);
    _percent.remove(id);
    if (_toDownload(row).isActive) {
      try {
        await _downloader.cancel(id);
      } catch (_) {}
    }
    await _unlinkOf(row);
    await _unlinkCompanions(row);
  }

  @override
  Future<void> cancel(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row == null || !_toDownload(row).isActive) return;
    await _removeRows([row], byUser: true);
  });

  @override
  Future<void> delete(Uri feedUrl, String guid) => _run(() async {
    final row = await _row(feedUrl, guid);
    if (row != null) await _removeRows([row], byUser: true);
  });

  @override
  Future<bool> deleteTemporary(Uri feedUrl, String guid) => _run(() async {
    if (!_temporary.contains((_key(feedUrl), guid))) return false;
    final row = await _row(feedUrl, guid);
    if (row != null) await _removeRows([row]);
    _temporary.remove((_key(feedUrl), guid));
    return true;
  });

  @override
  Future<void> deletePodcast(Uri feedUrl) => _run(() async {
    final rows = await (_db.select(
      _db.downloads,
    )..where((t) => t.feedUrl.equals(_key(feedUrl)))).get();
    await _removeRows(rows);
  });

  @override
  Future<void> deleteAll() => _run(
    () async =>
        _removeRows(await _db.select(_db.downloads).get(), byUser: true),
  );

  /// Removes downloads. All the rows go first, in one transaction (the whole
  /// selection survives a crash as one decision), then each transfer is
  /// stopped and each file unlinked; start-up reconciliation finishes what a
  /// crash interrupted. A deletion [byUser] is remembered (see
  /// [_userDeletedKey]).
  Future<void> _removeRows(
    List<DownloadRow> rows, {
    bool byUser = false,
  }) async {
    if (rows.isEmpty) return;
    await _db.transaction(() async {
      for (final row in rows) {
        _temporary.remove((row.feedUrl, row.guid));
        await _deleteRow(row);
        if (byUser) {
          await _db
              .into(_db.settings)
              .insertOnConflictUpdate(
                SettingRow(
                  key: _userDeletedKey(row.feedUrl, row.guid),
                  value: '1',
                ),
              );
        }
      }
    });
    for (final row in rows) {
      await _release(row);
    }
  }

  /// Deletes the row (and the transcript lines that came from the download
  /// and that the listener never opened, see `TranscriptSource`; every way a
  /// download goes passes through here). An index error is logged and does
  /// not stop the deletion.
  Future<void> _deleteRow(DownloadRow row) async {
    await (_db.delete(_db.downloads)..where(_is(row))).go();
    // The search index is optional: a failure there (a full disk, say) never
    // keeps the marker or the deletions that follow from happening.
    try {
      await _db.unindexDownloadedTranscript(row.feedUrl, row.guid);
    } catch (e) {
      debugPrint('Removing the transcript lines failed (${e.runtimeType}).');
    }
    await (_db.delete(
      _db.settings,
    )..where((s) => s.key.equals(_listMarkerKey(row.feedUrl, row.guid)))).go();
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

/// Rolls back an automatic acceptance whose foreground check failed at the
/// end of its transaction.
class _NotAccepted implements Exception {
  const _NotAccepted();
}
