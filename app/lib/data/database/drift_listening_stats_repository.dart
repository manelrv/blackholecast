import 'package:drift/drift.dart';

import '../../domain/listening_stats.dart';
import '../../domain/plain_text.dart' show decodeHtmlEntities;
import '../../domain/podcast_repository.dart';
import 'app_database.dart';
import 'change_watch.dart';
import 'sync_keys.dart';

export '../../domain/listening_stats.dart';

/// [ListeningStatsRepository] on the `listening_stats` table (S3). Synced
/// (S18): [add] stamps the rows (corrected clock, this installation) and
/// records them in the sync outbox, in the same transaction. Only this
/// installation's rows are ever written here; the other devices' rows are
/// applied by the sync engine and only read.
class DriftListeningStatsRepository implements ListeningStatsRepository {
  DriftListeningStatsRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Future<void> add(Iterable<StatsIncrement> increments) async {
    // Validate everything and merge repeated keys before the first write.
    final merged = <(String, String), List<int>>{};
    for (final i in increments) {
      if (parseStatsDay(i.day) == null) {
        throw ArgumentError.value(i.day, 'day', 'not a YYYY-MM-DD date');
      }
      if (i.listened.isNegative ||
          i.speedSaved.isNegative ||
          i.skipSaved.isNegative ||
          i.trimSaved.isNegative) {
        throw ArgumentError('Counters only grow: a negative increment');
      }
      final ms = [
        i.listened.inMilliseconds,
        i.speedSaved.inMilliseconds,
        i.skipSaved.inMilliseconds,
        i.trimSaved.inMilliseconds,
      ];
      if (ms.every((v) => v == 0)) continue;
      final key = (i.day, normalizeFeedUrl(i.feedUrl).toString());
      final sum = merged.putIfAbsent(key, () => [0, 0, 0, 0]);
      for (var n = 0; n < 4; n++) {
        sum[n] += ms[n];
      }
    }
    if (merged.isEmpty) return;
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      // One stamp for the whole batch: the rows differ by key, so each still
      // merges on its own. Each row is stamped after its own stored stamp
      // only, so a row stamped far ahead cannot push another past the
      // server's clamp.
      final t = _db.listeningStats;
      final olds = <(String, String), ListeningStatRow?>{};
      for (final MapEntry(key: (day, feed)) in merged.entries) {
        final old =
            await (_db.select(t)..where(
                  (r) =>
                      r.day.equals(day) &
                      r.feedUrl.equals(feed) &
                      r.deviceId.equals(deviceId),
                ))
                .getSingleOrNull();
        olds[(day, feed)] = old;
      }
      for (final MapEntry(key: (day, feed), value: add) in merged.entries) {
        final old = olds[(day, feed)];
        final at = await _db.allocateStamp(_clock(), after: old?.updatedAt);
        await _db
            .into(t)
            .insertOnConflictUpdate(
              ListeningStatsCompanion.insert(
                day: day,
                feedUrl: feed,
                deviceId: deviceId,
                listenedMs: Value((old?.listenedMs ?? 0) + add[0]),
                speedSavedMs: Value((old?.speedSavedMs ?? 0) + add[1]),
                skipSavedMs: Value((old?.skipSavedMs ?? 0) + add[2]),
                trimSavedMs: Value((old?.trimSavedMs ?? 0) + add[3]),
                updatedAt: at,
              ),
            );
        await _db.enqueueSync(
          SyncKind.listeningStats,
          statsKey(day, feed, deviceId),
        );
      }
    });
  }

  @override
  Stream<ListeningStats> watch(
    StatsRange range, {
    StatsBucket bucket = StatsBucket.day,
  }) => _db
      .watchChanges('listening_stats_changed', {
        _db.listeningStats,
        _db.podcasts,
        _db.listeningHistory,
        _db.episodeStates,
      })
      .asyncMap((_) => _read(range, bucket));

  Future<ListeningStats> _read(StatsRange range, StatsBucket bucket) async {
    final from = range.from, to = range.to;
    final t = _db.listeningStats;
    final rows =
        await (_db.select(t)..where((r) {
              var cond = const Constant(true) as Expression<bool>;
              if (from != null) {
                cond &= r.day.isBiggerOrEqualValue(statsDay(from));
              }
              if (to != null) {
                cond &= r.day.isSmallerThanValue(statsDay(to));
              }
              return cond;
            }))
            .get();

    var total = const StatsTotals();
    final perBucket = <DateTime, StatsTotals>{};
    final perFeed = <String, StatsTotals>{};
    for (final r in rows) {
      final day = parseStatsDay(r.day);
      if (day == null) continue;
      final value = StatsTotals(
        listened: Duration(milliseconds: r.listenedMs),
        speedSaved: Duration(milliseconds: r.speedSavedMs),
        skipSaved: Duration(milliseconds: r.skipSavedMs),
        trimSaved: Duration(milliseconds: r.trimSavedMs),
      );
      total += value;
      perBucket.update(
        _bucketStart(day, bucket),
        (v) => v + value,
        ifAbsent: () => value,
      );
      perFeed.update(r.feedUrl, (v) => v + value, ifAbsent: () => value);
    }

    final buckets = <StatsBucketTotals>[
      for (final start in _bucketStarts(from, to, bucket, perBucket.keys))
        _bucket(start, perBucket[start] ?? const StatsTotals()),
    ];
    final podcasts = await _podcasts(perFeed);
    return ListeningStats(
      total: total,
      buckets: List.unmodifiable(buckets),
      podcasts: List.unmodifiable(podcasts),
      episodesFinished: await _finished(from, to),
    );
  }

  static StatsBucketTotals _bucket(DateTime start, StatsTotals t) =>
      StatsBucketTotals(
        start: start,
        listened: t.listened,
        speedSaved: t.speedSaved,
        skipSaved: t.skipSaved,
        trimSaved: t.trimSaved,
      );

  static DateTime _bucketStart(DateTime day, StatsBucket bucket) =>
      switch (bucket) {
        StatsBucket.day => day,
        StatsBucket.month => DateTime(day.year, day.month),
        StatsBucket.year => DateTime(day.year),
      };

  static DateTime _next(DateTime start, StatsBucket bucket) => switch (bucket) {
    StatsBucket.day => DateTime(start.year, start.month, start.day + 1),
    StatsBucket.month => DateTime(start.year, start.month + 1),
    StatsBucket.year => DateTime(start.year + 1),
  };

  /// Every bucket of a bounded range, else the ones that hold time.
  static List<DateTime> _bucketStarts(
    DateTime? from,
    DateTime? to,
    StatsBucket bucket,
    Iterable<DateTime> withTime,
  ) {
    if (from == null || to == null) return withTime.toList()..sort();
    final end = DateTime(to.year, to.month, to.day);
    final out = <DateTime>[];
    for (
      var start = _bucketStart(
        DateTime(from.year, from.month, from.day),
        bucket,
      );
      start.isBefore(end);
      start = _next(start, bucket)
    ) {
      out.add(start);
    }
    return out;
  }

  /// The podcasts of [perFeed], most listened first, with their title and
  /// cover: the subscription's, else the newest history snapshot's, else the
  /// host of the feed URL.
  Future<List<PodcastStats>> _podcasts(Map<String, StatsTotals> perFeed) async {
    if (perFeed.isEmpty) return const [];
    final feeds = perFeed.keys.toList();
    final subscribed = {
      for (final p in await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.isIn(feeds))).get())
        p.feedUrl: p,
    };
    // Newest listen first: the first row of a feed is its newest snapshot.
    final h = _db.listeningHistory;
    final snapshots = <String, ListeningHistoryRow>{};
    for (final r
        in await (_db.select(h)
              ..where((r) => r.feedUrl.isIn(feeds))
              ..orderBy([
                (r) => OrderingTerm.desc(r.listenedAt),
                (r) => OrderingTerm.asc(r.guid),
              ]))
            .get()) {
      snapshots.putIfAbsent(r.feedUrl, () => r);
    }
    String? firstNonEmpty(Iterable<String?> values) {
      for (final v in values) {
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    final out = [
      for (final MapEntry(key: feed, value: t) in perFeed.entries)
        if (t.listened > Duration.zero || t.saved > Duration.zero)
          () {
            final uri = Uri.parse(feed);
            final image = firstNonEmpty([
              subscribed[feed]?.imageUrl,
              snapshots[feed]?.imageUrl,
            ]);
            return PodcastStats(
              feedUrl: uri,
              // Decoded when read: a title stored before entity decoding
              // (I33) keeps its raw entities until its feed is stored again.
              title: decodeHtmlEntities(
                firstNonEmpty([
                      subscribed[feed]?.title,
                      snapshots[feed]?.podcastTitle,
                    ]) ??
                    (uri.host.isEmpty ? feed : uri.host),
              ),
              imageUrl: image == null ? null : Uri.tryParse(image),
              listened: t.listened,
              speedSaved: t.speedSaved,
              skipSaved: t.skipSaved,
              trimSaved: t.trimSaved,
            );
          }(),
    ];
    out.sort((a, b) {
      final byTime = b.listened.compareTo(a.listened);
      if (byTime != 0) return byTime;
      final bySaved = b.saved.compareTo(a.saved);
      if (bySaved != 0) return bySaved;
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle != 0
          ? byTitle
          : a.feedUrl.toString().compareTo(b.feedUrl.toString());
    });
    return out;
  }

  /// Episodes whose played mark is inside the range, in local time.
  Future<int> _finished(DateTime? from, DateTime? to) async {
    final s = _db.episodeStates;
    final count = s.guid.count();
    final query = _db.selectOnly(s)
      ..addColumns([count])
      ..where(s.played.equals(true) & s.playedAt.isNotNull());
    if (from != null) {
      query.where(
        s.playedAt.isBiggerOrEqualValue(
          DateTime(from.year, from.month, from.day).toUtc(),
        ),
      );
    }
    if (to != null) {
      query.where(
        s.playedAt.isSmallerThanValue(
          DateTime(to.year, to.month, to.day).toUtc(),
        ),
      );
    }
    return (await query.getSingle()).read(count) ?? 0;
  }
}
