import 'package:drift/drift.dart';

import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/queue_repository.dart';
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
class DriftQueueRepository implements QueueRepository {
  DriftQueueRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  String _key(Podcast podcast) => normalizeFeedUrl(podcast.feedUrl).toString();

  @override
  Stream<List<QueueEntry>> watch() => _entriesQuery().watch().map(_toEntries);

  JoinedSelectStatement<HasResultSet, dynamic> _entriesQuery() {
    final items = _db.queueItems;
    return _db.select(items).join([
      innerJoin(
        _db.episodes,
        _db.episodes.feedUrl.equalsExp(items.feedUrl) &
            _db.episodes.guid.equalsExp(items.guid),
      ),
      // A removed podcast has no queue: its rows stay out of the view.
      innerJoin(
        _db.podcasts,
        _db.podcasts.feedUrl.equalsExp(items.feedUrl) &
            _db.podcasts.removed.equals(false),
      ),
    ])..orderBy([OrderingTerm.asc(items.position)]);
  }

  List<QueueEntry> _toEntries(List<TypedResult> rows) => List.unmodifiable([
    for (final row in rows)
      QueueEntry(
        podcast: podcastFromRow(row.readTable(_db.podcasts), const []),
        episode: episodeFromRow(row.readTable(_db.episodes)),
      ),
  ]);

  /// Runs [body] in a transaction; stamps the queue when it reports a change.
  Future<T> _write<T>(Future<(T, bool)> Function() body) async {
    final deviceId = await _db.deviceId();
    final now = _clock();
    return _db.transaction(() async {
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
      final (result, changed) = await body();
      if (changed || dropped > 0) await _db.stampQueue(now, deviceId);
      return result;
    });
  }

  Future<List<QueueItemRow>> _rows() => (_db.select(
    _db.queueItems,
  )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();

  Future<void> _add(Podcast podcast, Episode episode, {required bool first}) =>
      _write(() async {
        final feedUrl = _key(podcast);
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
  Future<void> move(int oldIndex, int newIndex) => _write(() async {
    final rows = await _rows();
    // The indexes are positions in what watch() shows. Rows that are not
    // shown (their feed is not stored yet) keep their slots.
    final shown = {
      for (final row in await _entriesQuery().get())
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
  Future<void> remove(Podcast podcast, Episode episode) => _write(() async {
    final feedUrl = _key(podcast);
    final removed =
        await (_db.delete(_db.queueItems)..where(
              (t) => t.feedUrl.equals(feedUrl) & t.guid.equals(episode.guid),
            ))
            .go();
    if (removed == 0) return (null, false);
    await _db.renumberQueue();
    return (null, true);
  });

  @override
  Future<void> clear() => _write(() async {
    final removed = await _db.delete(_db.queueItems).go();
    return (null, removed > 0);
  });

  @override
  Future<QueueEntry?> takeFirst() => _write(() async {
    final entries = _toEntries(await _entriesQuery().get());
    if (entries.isEmpty) return (null, false);
    final first = entries.first;
    final feedUrl = normalizeFeedUrl(first.podcast.feedUrl).toString();
    await (_db.delete(_db.queueItems)..where(
          (t) => t.feedUrl.equals(feedUrl) & t.guid.equals(first.episode.guid),
        ))
        .go();
    await _db.renumberQueue();
    return (first, true);
  });
}
