import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `listening_stats` item kind (S3): what the engine sends, two devices
/// seeing each other's counters, the merge rule and the rows that are refused
/// on either side.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;
  late String aId;
  late String bId;

  const feed = 'https://a.example.com/feed';
  const day = '2026-05-01';
  Duration s(int seconds) => Duration(seconds: seconds);

  setUp(() async {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
    aId = await a.db.deviceId();
    bId = await b.db.deviceId();
  });

  Future<void> listen(
    SyncDevice d,
    int seconds, {
    String forDay = day,
    String forFeed = feed,
    int saved = 0,
    int trim = 0,
  }) => d.stats.add([
    StatsIncrement(
      day: forDay,
      feedUrl: Uri.parse(forFeed),
      listened: s(seconds),
      speedSaved: s(saved),
      trimSaved: s(trim),
    ),
  ]);

  List<Map<String, Object?>> sent() => [
    for (final request in server.requests)
      for (final item
          in (((request['changes'] as Map?) ?? const {})['listening_stats']
                  as List?) ??
              const [])
        item as Map<String, Object?>,
  ];

  Future<ListeningStats> totals(SyncDevice d) =>
      d.stats.watch(StatsRange.all).first;

  Future<List<ListeningStatRow>> rows(SyncDevice d) =>
      d.db.select(d.db.listeningStats).get();

  Future<void> localRow(
    SyncDevice d,
    String forDay,
    String forFeed,
    String device, {
    int listened = 1000,
    required DateTime at,
  }) => d.db
      .into(d.db.listeningStats)
      .insert(
        ListeningStatsCompanion.insert(
          day: forDay,
          feedUrl: forFeed,
          deviceId: device,
          listenedMs: Value(listened),
          updatedAt: at,
        ),
      );

  test('the first run of a build with statistics pulls everything once, '
      'even after the history full pull (review R1-001)', () async {
    await a.sync();
    // B uploads counters while A runs a build without statistics: A's
    // cursor moves past them without storing them.
    await listen(b, 40);
    await b.sync();
    await a.sync();
    await a.db.delete(a.db.listeningStats).go();
    // The history-only level of the previous build.
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('1')));

    await a.sync();

    expect((await totals(a)).total.listened, s(40));
    expect(await a.setting(SyncKeys.historyPulled), SyncKeys.fullPullLevel);
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });

  test('counters are sent with their key and acknowledged', () async {
    await listen(a, 90, saved: 30);
    await a.sync();
    final item = sent().single;
    expect(item, containsPair('day', day));
    expect(item, containsPair('feed_url', feed));
    expect(item, containsPair('device_id', aId));
    expect(item, containsPair('listened_ms', 90000));
    expect(item, containsPair('speed_saved_ms', 30000));
    expect(item, containsPair('skip_saved_ms', 0));
    expect(item['updated_at'], ms(a.now));
    expect(await a.outbox(), isEmpty, reason: 'acknowledged');
    expect(server.listeningStat('u1', day, feed, aId), isNotNull);
  });

  test('the full pull level is 6 and a level-5 device pulls once more '
      'and sees the trim time it missed', () async {
    expect(SyncKeys.fullPullLevel, '6');
    await a.sync();
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('5')));
    server.seedListeningStat(
      'u1',
      day: day,
      feedUrl: feed,
      deviceId: 'dev-x',
      listenedMs: 9000,
      trimSavedMs: 4000,
      updatedAt: ms(a.now),
    );
    final before = server.requests.length;
    await a.sync();
    expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
    expect((await totals(a)).total.trimSaved, s(4));
    expect(await a.setting(SyncKeys.historyPulled), '6');
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });

  test('trim time is sent and arrives on the other device', () async {
    await listen(a, 90, trim: 12);
    await a.sync();
    expect(sent().single, containsPair('trim_saved_ms', 12000));
    await b.sync();
    expect((await totals(b)).total.trimSaved, s(12));
  });

  test('an item without trim_saved_ms (older app) reads as 0', () async {
    server.seedListeningStat(
      'u1',
      day: day,
      feedUrl: feed,
      deviceId: 'dev-x',
      listenedMs: 5000,
      updatedAt: ms(a.now),
    );
    await a.sync();
    expect((await rows(a)).single.trimSavedMs, 0);
  });

  test('both devices\' counters are visible on each', () async {
    await listen(a, 100);
    await listen(b, 40, forDay: '2026-05-02');
    await a.sync();
    await b.sync();
    await a.sync();
    for (final d in [a, b]) {
      expect((await totals(d)).total.listened, s(140));
      expect(await rows(d), hasLength(2));
    }
    expect((await rows(a)).map((r) => r.deviceId).toSet(), {aId, bId});
  });

  test('the same day and feed on two devices stay two rows', () async {
    await listen(a, 100);
    await listen(b, 40);
    await a.sync();
    await b.sync();
    await a.sync();
    final all = await rows(a);
    expect(
      {for (final r in all) r.deviceId: r.listenedMs},
      {aId: 100000, bId: 40000},
    );
    expect((await totals(a)).total.listened, s(140));
  });

  test('applying never queues anything, and never edits another '
      'device\'s row when this one listens', () async {
    await listen(b, 40);
    await b.sync();
    await a.sync();
    expect(await a.outbox(), isEmpty);
    await listen(a, 10);
    await a.sync();
    final theirs = (await rows(a)).singleWhere((r) => r.deviceId == bId);
    expect(theirs.listenedMs, 40000);
    expect(server.listeningStat('u1', day, feed, bId)!['listened_ms'], 40000);
  });

  test('a counter that grows is sent again and wins', () async {
    await listen(a, 30);
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    await listen(a, 30);
    await a.sync();
    await b.sync();
    expect((await totals(b)).total.listened, s(60));
    expect(sent(), hasLength(2));
  });

  test(
    'a newer remote row replaces the local copy, an older one loses',
    () async {
      final t = DateTime.utc(2026, 5, 1, 7);
      await localRow(a, day, feed, 'dev-x', listened: 9000, at: t);
      await localRow(a, '2026-05-02', feed, 'dev-x', listened: 1000, at: t);
      // Older than the local row: loses. Newer: wins.
      server.seedListeningStat(
        'u1',
        day: day,
        feedUrl: feed,
        deviceId: 'dev-x',
        listenedMs: 500,
        updatedAt: ms(t) - 1,
      );
      server.seedListeningStat(
        'u1',
        day: '2026-05-02',
        feedUrl: feed,
        deviceId: 'dev-x',
        listenedMs: 7000,
        skipSavedMs: 2000,
        updatedAt: ms(t) + 1,
      );
      await a.sync();
      final byDay = {for (final r in await rows(a)) r.day: r};
      expect(byDay[day]!.listenedMs, 9000);
      expect(byDay['2026-05-02']!.listenedMs, 7000);
      expect(byDay['2026-05-02']!.skipSavedMs, 2000);
      expect(
        byDay['2026-05-02']!.updatedAt,
        DateTime.fromMillisecondsSinceEpoch(ms(t) + 1, isUtc: true),
      );
      expect(await a.outbox(), isEmpty);
    },
  );

  test('an older re-push of a row loses on the server', () async {
    await listen(a, 100);
    await a.sync();
    final stored = server.listeningStat('u1', day, feed, aId)!;
    server.seedListeningStat(
      'u1',
      day: day,
      feedUrl: feed,
      deviceId: aId,
      listenedMs: 1,
      updatedAt: (stored['updated_at']! as int) - 10,
    );
    expect(server.listeningStat('u1', day, feed, aId)!['listened_ms'], 100000);
    await b.sync();
    expect(
      (await rows(b)).singleWhere((r) => r.deviceId == aId).listenedMs,
      100000,
    );
  });

  test(
    'the account\'s first sign-in queues this device\'s rows only',
    () async {
      await listen(a, 30);
      await localRow(a, day, feed, 'dev-x', at: DateTime.utc(2026, 5, 1));
      await a.sync();
      expect(sent(), hasLength(1));
      expect(sent().single['device_id'], aId);
      expect(server.allListeningStats('u1'), hasLength(1));
    },
  );

  test('rows the server would refuse are never sent, and do not block the '
      'others', () async {
    await listen(a, 30);
    await listen(a, 5, forFeed: 'https://user:pw@a.example.com/feed');
    await listen(a, 5, forFeed: 'ftp://a.example.com/feed');
    await listen(a, 5, forFeed: 'https://a.example.com/${'x' * 2100}');
    // A day that does not exist, behind the repository's back.
    await localRow(a, '2026-02-30', feed, aId, at: a.now);
    await a.db.enqueueSync(
      SyncKind.listeningStats,
      statsKey('2026-02-30', feed, aId),
    );
    await listen(a, 5, forDay: '1999-12-31');
    // Empty userinfo and a stamp before 1970, behind the repository's back:
    // the server refuses both (verifier).
    for (final (forFeed, at) in [
      ('https://@b.example.com/feed', a.now),
      ('https://c.example.com/feed', DateTime.utc(1969, 12, 31)),
    ]) {
      await localRow(a, day, forFeed, aId, at: at);
      await a.db.enqueueSync(
        SyncKind.listeningStats,
        statsKey(day, forFeed, aId),
      );
    }
    await a.sync();
    expect(sent().map((i) => i['feed_url']), [feed]);
    expect(await a.outbox(), isEmpty);
    expect(server.allListeningStats('u1'), hasLength(1));
  });

  test('feed URLs Go url.Parse refuses are never sent; valid escapes are '
      '(verifier)', () async {
    const escaped = 'https://a.example.com/a%20b/feed';
    for (final bad in [
      'https://a%2Fb.test/rss',
      'https://a%20b.test/rss',
      'https://a%40b.test/rss',
      'https://a.example.com/f%zz',
      'https://a.example.com/f%2',
    ]) {
      await localRow(a, day, bad, aId, at: a.now);
      await a.db.enqueueSync(SyncKind.listeningStats, statsKey(day, bad, aId));
    }
    await localRow(a, day, escaped, aId, at: a.now);
    await a.db.enqueueSync(
      SyncKind.listeningStats,
      statsKey(day, escaped, aId),
    );
    await a.sync();
    expect(sent().map((i) => i['feed_url']), [escaped]);
    expect(await a.outbox(), isEmpty);
  });

  test('a queued key of another device or without a row is dropped', () async {
    await localRow(a, day, feed, 'dev-x', at: DateTime.utc(2026, 5, 1));
    await a.db.enqueueSync(
      SyncKind.listeningStats,
      statsKey(day, feed, 'dev-x'),
    );
    await a.db.enqueueSync(
      SyncKind.listeningStats,
      statsKey('2026-05-09', feed, aId),
    );
    await a.db.enqueueSync(SyncKind.listeningStats, 'garbage');
    await a.sync();
    expect(sent(), isEmpty);
    expect(await a.outbox(), isEmpty);
  });

  test('refused rows from the server are ignored, valid ones apply', () async {
    final t = ms(a.now);
    for (final (d, f, listened) in [
      ('2026-02-30', feed, 1000),
      ('2026-05-01', 'https://user:pw@a.example.com/feed', 2000),
      ('2026-05-01', 'ftp://a.example.com/feed', 3000),
      ('2026-05-01', feed, -4000),
    ]) {
      server.seedListeningStat(
        'u1',
        day: d,
        feedUrl: f,
        listenedMs: listened,
        updatedAt: t,
      );
    }
    server.seedListeningStat(
      'u1',
      day: '2026-05-03',
      feedUrl: 'https://A.example.com:443/feed',
      listenedMs: 5000,
      updatedAt: t,
    );
    await a.sync();
    final all = await rows(a);
    expect(all, hasLength(1));
    expect(all.single.feedUrl, feed, reason: 'normalized');
    expect(all.single.listenedMs, 5000);
  });

  test('a device that joins later sees the counters of the others', () async {
    await listen(a, 60);
    await a.sync();
    final fresh = SyncDevice(server);
    await listen(fresh, 10);
    await fresh.sync();
    expect((await totals(fresh)).total.listened, s(70));
  });
}
