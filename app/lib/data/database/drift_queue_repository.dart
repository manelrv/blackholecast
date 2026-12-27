import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../domain/local_files.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/queue_repository.dart';
import '../local_files/drift_local_file_library.dart'
    show defaultLocalFilesDirectory, localFileFromRow;
import '../sync/queue_projection.dart';
import '../sync/sync_engine.dart' show SyncEngine;
import 'app_database.dart';
import 'row_mapping.dart';

/// [QueueRepository] on the device database (`queue_items`).
///
/// Positions are always 0..n-1 in play order. Every change that alters the
/// queue is written in one transaction together with the queue stamp
/// (`queue_meta`: UTC `updated_at` from [clock] and the installation's
/// `device_id`); calls that change nothing leave the stamp alone.
///
/// A removed podcast has no queue: its rows are not shown, are dropped by the
/// next write, and it cannot be queued. Rows whose episode is not stored are
/// not shown. The next write drops those
/// whose feed this device has refreshed and which lack the episode (it left
/// the feed), or whose subscription was removed. Rows of a feed that has not
/// been fetched yet stay (T5): a queue received from another device can name
/// episodes of a podcast this device has not refreshed, and they show once its
/// feed is stored.
///
/// Files of My files (I42, S7) queue under their reserved feed URL and id,
/// next to episodes: they show while their `local_files` row exists, and
/// deleting the file removes them (`DriftLocalFileLibrary.delete`). They never
/// leave the device (S4): a change that only touches them is not stamped and
/// queues no sync entry, and the sync leaves them out of the list it sends.
class DriftQueueRepository implements QueueRepository {
  DriftQueueRepository(
    this._db, {
    DateTime Function()? clock,
    Future<Directory> Function()? directory,
  }) : _clock = clock ?? DateTime.now,
       _directory = directory ?? defaultLocalFilesDirectory;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// The folder of the copies of My files (their covers are paths in it).
  final Future<Directory> Function() _directory;

  String _key(Podcast podcast) => normalizeFeedUrl(podcast.feedUrl).toString();

  @override
  Stream<List<QueueEntry>> watch() =>
      _entriesQuery().watch().asyncMap(_toEntries);

  /// The queue rows with what they point at: an episode of a live podcast, or
  /// a file of My files. A row whose target is missing is not part of the view
  /// (see [_isShown]).
  JoinedSelectStatement<HasResultSet, dynamic> _entriesQuery() {
    final items = _db.queueItems;
    return _db.select(items).join([
      leftOuterJoin(
        _db.episodes,
        _db.episodes.feedUrl.equalsExp(items.feedUrl) &
            _db.episodes.guid.equalsExp(items.guid),
      ),
      // A removed podcast has no queue: its rows stay out of the view.
      leftOuterJoin(
        _db.podcasts,
        _db.podcasts.feedUrl.equalsExp(items.feedUrl) &
            _db.podcasts.removed.equals(false),
      ),
      leftOuterJoin(
        _db.localFiles,
        items.feedUrl.equals(localFilesFeedUrlText) &
            _db.localFiles.id.equalsExp(items.guid),
      ),
    ])..orderBy([OrderingTerm.asc(items.position)]);
  }

  bool _isShown(TypedResult row) {
    if (isLocalFeedUrl(row.readTable(_db.queueItems).feedUrl)) {
      return row.readTableOrNull(_db.localFiles) != null;
    }
    return row.readTableOrNull(_db.episodes) != null &&
        row.readTableOrNull(_db.podcasts) != null;
  }

  Future<List<QueueEntry>> _toEntries(List<TypedResult> rows) async {
    final shown = rows.where(_isShown).toList();
    final folder = shown.any((r) => r.readTableOrNull(_db.localFiles) != null)
        ? (await _directory()).path
        : '';
    return List.unmodifiable([
      for (final row in shown)
        if (row.readTableOrNull(_db.localFiles) case final file?)
          () {
            final local = localFileFromRow(file, folder);
            return QueueEntry(podcast: local.podcast, episode: local.episode);
          }()
        else
          QueueEntry(
            podcast: podcastFromRow(row.readTable(_db.podcasts), const []),
            episode: episodeFromRow(row.readTable(_db.episodes)),
          ),
    ]);
  }

  /// Runs [body] in a transaction; stamps the queue when it reports a change.
  ///
  /// The stamp (and the `queue` outbox entry it records) follows the subject
  /// of the action, not the outcome: a write whose subject is a normal
  /// episode stamps whatever the order ends up as, as before My files; a write
  /// whose subject is only entries that never leave the device
  /// ([_Subject.localOnly]: files of My files, S4, and episodes whose guid
  /// carries credentials, S8 of build 22) never does, unless it also dropped
  /// orphaned rows that were part of what is sent ([_shared]). Otherwise a
  /// private-only edit would push this device's older view of the shared queue
  /// over another device's newer one.
  Future<T> _write<T>(Future<(T, bool)> Function(_Subject subject) body) async {
    final deviceId = await _db.deviceId();
    final now = _clock();
    return _db.transaction(() async {
      final before = await _shared();
      final dropped = await _db.customUpdate(
        // Rows of a removed podcast go whether or not the episode is stored;
        // others only when their feed was fetched here and lacks the episode.
        'DELETE FROM queue_items WHERE EXISTS (SELECT 1 FROM podcasts p '
        'WHERE p.feed_url = queue_items.feed_url AND p.removed = 1) '
        'OR (NOT EXISTS (SELECT 1 FROM episodes e '
        'WHERE e.feed_url = queue_items.feed_url AND e.guid = queue_items.guid) '
        'AND EXISTS (SELECT 1 FROM podcasts p '
        'WHERE p.feed_url = queue_items.feed_url AND '
        '(p.last_refreshed_at IS NOT NULL OR EXISTS (SELECT 1 FROM episodes '
        'e2 WHERE e2.feed_url = p.feed_url))))',
        updates: {_db.queueItems},
      );
      // Dropping orphans is a change of the queue like any other.
      if (dropped > 0) await _db.renumberQueue();
      final droppedShared = dropped > 0 && !listEquals(before, await _shared());
      final subject = _Subject();
      final (result, changed) = await body(subject);
      if (droppedShared || (changed && !subject.localOnly)) {
        await _db.stampQueue(now, deviceId);
      }
      return result;
    });
  }

  /// Whether an entry never leaves the device: a file of My files, or one the
  /// server is never given (see [SyncEngine.syncableQueueEntry]). Public so
  /// that unsubscribing applies the same rule.
  static bool staysOnDevice(String feedUrl, String guid) =>
      isLocalFeedUrl(feedUrl) || !SyncEngine.syncableQueueEntry(feedUrl, guid);

  /// The entries of the queue that go to the server, in order
  /// ([QueueProjection.sent]).
  Future<List<(String, String)>> _shared() async {
    final removed = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.removed.equals(true))).get())
        p.feedUrl,
    };
    return [
      for (final r in QueueProjection.of(
        await _rows(),
        removedFeeds: removed,
        syncable: SyncEngine.syncableQueueEntry,
      ).sent)
        (r.feedUrl, r.guid),
    ];
  }

  Future<List<QueueItemRow>> _rows() => (_db.select(
    _db.queueItems,
  )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();

  Future<void> _add(Podcast podcast, Episode episode, {required bool first}) =>
      _write((subject) async {
        final feedUrl = _key(podcast);
        subject.localOnly = staysOnDevice(feedUrl, episode.guid);
        if (isLocalFeedUrl(feedUrl)) {
          // A file that was deleted meanwhile (a stale tap) cannot be queued.
          final file = await (_db.select(
            _db.localFiles,
          )..where((f) => f.id.equals(episode.guid))).getSingleOrNull();
          if (file == null) return (null, false);
        } else {
          final stored =
              await (_db.select(_db.episodes)..where(
                    (e) =>
                        e.feedUrl.equals(feedUrl) & e.guid.equals(episode.guid),
                  ))
                  .getSingleOrNull();
          if (stored == null) return (null, false);
          // A removed podcast cannot be queued (a stale tap after a remote
          // unsubscribe).
          final owner = await (_db.select(
            _db.podcasts,
          )..where((p) => p.feedUrl.equals(feedUrl))).getSingleOrNull();
          if (owner?.removed ?? false) return (null, false);
        }
        final rows = await _rows();
        final position = first || rows.isEmpty
            ? -1
            : rows.map((r) => r.position).reduce((a, b) => a > b ? a : b) + 1;
        await _db
            .into(_db.queueItems)
            .insert(
              QueueItemsCompanion.insert(
                feedUrl: feedUrl,
                guid: episode.guid,
                position: position,
                addedAt: _clock().toUtc(),
              ),
              mode: InsertMode.insertOrReplace,
            );
        await _db.renumberQueue();
        return (null, true);
      });

  @override
  Future<void> playNext(Podcast podcast, Episode episode) =>
      _add(podcast, episode, first: true);

  @override
  Future<void> addLast(Podcast podcast, Episode episode) =>
      _add(podcast, episode, first: false);

  @override
  Future<void> move(int oldIndex, int newIndex) => _write((subject) async {
    final rows = await _rows();
    // The indexes are positions in what watch() shows. Rows that are not
    // shown (their feed is not stored yet) keep their slots.
    final shown = {
      for (final row in (await _entriesQuery().get()).where(_isShown))
        (
          row.readTable(_db.queueItems).feedUrl,
          row.readTable(_db.queueItems).guid,
        ),
    };
    bool isShown(QueueItemRow r) => shown.contains((r.feedUrl, r.guid));
    final visible = [
      for (final r in rows)
        if (isShown(r)) r,
    ];
    RangeError.checkValidIndex(oldIndex, visible, 'oldIndex');
    RangeError.checkValidIndex(newIndex, visible, 'newIndex');
    if (oldIndex == newIndex) return (null, false);
    final moved = visible[oldIndex];
    subject.localOnly = staysOnDevice(moved.feedUrl, moved.guid);
    final order = [...visible]..removeAt(oldIndex);
    order.insert(newIndex, moved);
    var next = 0;
    final all = [for (final r in rows) isShown(r) ? order[next++] : r];
    for (final (i, row) in all.indexed) {
      await (_db.update(_db.queueItems)..where(
            (t) => t.feedUrl.equals(row.feedUrl) & t.guid.equals(row.guid),
          ))
          .write(QueueItemsCompanion(position: Value(i)));
    }
    return (null, true);
  });

  @override
  Future<void> remove(Podcast podcast, Episode episode) =>
      _write((subject) async {
        final feedUrl = _key(podcast);
        subject.localOnly = staysOnDevice(feedUrl, episode.guid);
        final removed =
            await (_db.delete(_db.queueItems)..where(
                  (t) =>
                      t.feedUrl.equals(feedUrl) & t.guid.equals(episode.guid),
                ))
                .go();
        if (removed == 0) return (null, false);
        await _db.renumberQueue();
        return (null, true);
      });

  @override
  Future<void> clear() => _write((subject) async {
    subject.localOnly = (await _rows()).every(
      (r) => staysOnDevice(r.feedUrl, r.guid),
    );
    final removed = await _db.delete(_db.queueItems).go();
    return (null, removed > 0);
  });

  @override
  Future<QueueEntry?> takeFirst() => _write((subject) async {
    final entries = await _toEntries(await _entriesQuery().get());
    if (entries.isEmpty) return (null, false);
    final first = entries.first;
    final feedUrl = normalizeFeedUrl(first.podcast.feedUrl).toString();
    subject.localOnly = staysOnDevice(feedUrl, first.episode.guid);
    await (_db.delete(_db.queueItems)..where(
          (t) => t.feedUrl.equals(feedUrl) & t.guid.equals(first.episode.guid),
        ))
        .go();
    await _db.renumberQueue();
    return (first, true);
  });
}

/// What an action of the queue is about, set by its body.
class _Subject {
  /// Whether the action touches only entries that never leave the device.
  bool localOnly = false;
}
