import 'package:drift/drift.dart';

import '../../domain/listening_history.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast.dart';
import '../../domain/plain_text.dart' show decodeHtmlEntities;
import '../../domain/podcast_repository.dart';
import 'app_database.dart';
import 'row_mapping.dart';
import 'sync_keys.dart';

export '../../domain/listening_history.dart';

/// [HistoryRepository] on the `listening_history` table (S2, S3). Synced
/// (S18): every write stamps the row (corrected clock, this installation) and
/// records it in the sync outbox, in the same transaction. Rows are never
/// deleted: removing or clearing sets the `removed` tombstone.
///
/// `listened_at` is the stamp of the write that recorded the listen, so the
/// order of the history follows the corrected clock like every other synced
/// item. A row belongs to no podcast row: it survives unsubscribing.
class DriftHistoryRepository implements HistoryRepository {
  DriftHistoryRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  static String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  @override
  Stream<List<HistoryEntry>> watch() {
    final h = _db.listeningHistory;
    final query =
        _db.select(h).join([
            // The stored podcast and episode only count for a subscribed
            // podcast: an unsubscribed one plays from the snapshot.
            leftOuterJoin(
              _db.podcasts,
              _db.podcasts.feedUrl.equalsExp(h.feedUrl) &
                  _db.podcasts.removed.equals(false),
            ),
            leftOuterJoin(
              _db.episodes,
              _db.episodes.feedUrl.equalsExp(h.feedUrl) &
                  _db.episodes.guid.equalsExp(h.guid) &
                  _db.podcasts.feedUrl.isNotNull(),
            ),
          ])
          ..where(h.removed.equals(false))
          ..orderBy([
            OrderingTerm.desc(h.listenedAt),
            OrderingTerm.desc(h.updatedAt),
            OrderingTerm.asc(h.guid),
          ]);
    return query.watch().map(
      (rows) => List.unmodifiable([
        for (final r in rows)
          _entry(
            r.readTable(h),
            r.readTableOrNull(_db.podcasts),
            r.readTableOrNull(_db.episodes),
          ),
      ]),
    );
  }

  static HistoryEntry _entry(
    ListeningHistoryRow row,
    PodcastRow? podcast,
    EpisodeRow? episode,
  ) => HistoryEntry(
    feedUrl: Uri.parse(row.feedUrl),
    guid: row.guid,
    listenedAt: row.listenedAt.toUtc(),
    // The snapshot is never rewritten: titles stored before entity decoding
    // (I33) are decoded when read.
    episodeTitle: decodeHtmlEntities(row.episodeTitle),
    podcastTitle: decodeHtmlEntities(row.podcastTitle),
    enclosureUrl: Uri.parse(row.enclosureUrl),
    imageUrl: row.imageUrl.isEmpty ? null : Uri.tryParse(row.imageUrl),
    duration: row.durationMs > 0
        ? Duration(milliseconds: row.durationMs)
        : null,
    publishedAt: row.publishedAt?.toUtc(),
    storedPodcast: podcast == null ? null : podcastFromRow(podcast, const []),
    storedEpisode: podcast == null || episode == null
        ? null
        : episodeFromRow(episode),
  );

  @override
  Future<void> record(
    Podcast podcast,
    Episode episode, {
    Duration? duration,
  }) async {
    final key = _key(podcast.feedUrl);
    final deviceId = await _db.deviceId();
    final length = episode.duration ?? duration;
    await _db.transaction(() async {
      // A file of My files that was deleted since the listen was counted (the
      // recorder writes a moment later): no row for a file that is gone. The
      // check shares the transaction of `LocalFileLibrary.delete`, so the
      // delete either comes after this write and removes its row, or comes
      // first and this writes nothing.
      if (isLocalFeedUrl(key)) {
        final file = await (_db.select(
          _db.localFiles,
        )..where((f) => f.id.equals(episode.guid))).getSingleOrNull();
        if (file == null) return;
      }
      final stored =
          await (_db.select(_db.listeningHistory)..where(
                (r) => r.feedUrl.equals(key) & r.guid.equals(episode.guid),
              ))
              .getSingleOrNull();
      final (stamp: at, time: listenedAt) = await _db.allocateStampAt(
        _clock(),
        after: stored?.updatedAt,
      );
      await _db
          .into(_db.listeningHistory)
          .insertOnConflictUpdate(
            ListeningHistoryCompanion.insert(
              feedUrl: key,
              guid: episode.guid,
              listenedAt: listenedAt,
              episodeTitle: episode.title,
              podcastTitle: podcast.title,
              imageUrl: Value(
                (episode.imageUrl ?? podcast.imageUrl)?.toString() ?? '',
              ),
              enclosureUrl: episode.enclosure.url.toString(),
              durationMs: Value(length?.inMilliseconds ?? 0),
              publishedAt: Value(episode.publishedAt?.toUtc()),
              removed: const Value(false),
              updatedAt: at,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(
        SyncKind.history,
        episodeStateKey(key, episode.guid),
      );
    });
  }

  /// What a removed entry keeps: the key (untouched), the listen time and the
  /// stamp the sync item carries. The snapshot is scrubbed: nothing of what
  /// the user listened to stays on the device once they removed it. The sync
  /// item of a scrubbed row sends an empty snapshot (see `SyncEngine`).
  static ListeningHistoryCompanion _tombstone(DateTime at, String deviceId) =>
      ListeningHistoryCompanion(
        removed: const Value(true),
        episodeTitle: const Value(''),
        podcastTitle: const Value(''),
        imageUrl: const Value(''),
        enclosureUrl: const Value(''),
        durationMs: const Value(0),
        publishedAt: const Value(null),
        updatedAt: Value(at),
        deviceId: Value(deviceId),
      );

  @override
  Future<void> remove(Uri feedUrl, String guid) async {
    final key = _key(feedUrl);
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row =
          await (_db.select(_db.listeningHistory)..where(
                (r) =>
                    r.feedUrl.equals(key) &
                    r.guid.equals(guid) &
                    r.removed.equals(false),
              ))
              .getSingleOrNull();
      if (row == null) return;
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(_db.listeningHistory)
            ..where((r) => r.feedUrl.equals(key) & r.guid.equals(guid)))
          .write(_tombstone(at, deviceId));
      await _db.enqueueSync(SyncKind.history, episodeStateKey(key, guid));
    });
  }

  @override
  Future<int> clear() async {
    final deviceId = await _db.deviceId();
    return _db.transaction(() async {
      final rows = await (_db.select(
        _db.listeningHistory,
      )..where((r) => r.removed.equals(false))).get();
      if (rows.isEmpty) return 0;
      // One stamp per entry, each after its own stored one only: the items
      // differ by key and merge on their own, and an entry stamped far ahead
      // must not push the stamp of another past the server's clamp.
      for (final r in rows) {
        final at = await _db.allocateStamp(_clock(), after: r.updatedAt);
        await (_db.update(_db.listeningHistory)..where(
              (x) => x.feedUrl.equals(r.feedUrl) & x.guid.equals(r.guid),
            ))
            .write(_tombstone(at, deviceId));
      }
      // Entries of My files are cleared too, but never synced (S4).
      final synced = rows.where((r) => !isLocalFeedUrl(r.feedUrl)).toList();
      if (synced.isEmpty) return rows.length;
      final first = await _db.allocateOutboxGenerations(synced.length);
      await _db.batch((batch) {
        batch.insertAll(_db.syncOutbox, [
          for (final (i, r) in synced.indexed)
            SyncOutboxCompanion.insert(
              kind: SyncKind.history,
              itemKey: episodeStateKey(r.feedUrl, r.guid),
              enqueuedAt: first + i,
            ),
        ], mode: InsertMode.insertOrReplace);
      });
      return rows.length;
    });
  }
}
