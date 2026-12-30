// Measurement behind T1 and T4 of odd/tasks/build-23.md, not a check: 170
// generated feeds (the episode counts of integration_test/support/
// perf_server.dart) in a file database that a background isolate serves, as on
// the device. It prints times and memory and asserts nothing; skipped unless
// BHC_PERF is set:
//
//   BHC_PERF=1 DESC=300 flutter test test/data/database/first_emission_perf_test.dart
//
// DESC is the length of each episode's description in "text " words (default
// 40). The numbers of a desktop are not the numbers of a phone: compare runs
// of the same machine.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:drift/native.dart';
import 'package:blackholecast/data/database/row_mapping.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/seed_library.dart';

final _skip = Platform.environment['BHC_PERF'] == null
    ? 'a measurement: set BHC_PERF=1'
    : null;

int episodeCount(int i) =>
    i % 20 == 0 ? 1000 + (i * 37) % 2001 : 100 + (i * 53) % 201;

/// Episode [e] of a feed was published [e] days ago (about 7 per feed are
/// within Home's window).
String _pubDate(int e) {
  final t = DateTime.now().toUtc().subtract(Duration(days: e));
  const d = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const m = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d[t.weekday - 1]}, ${two(t.day)} ${m[t.month - 1]} ${t.year} '
      '${two(t.hour)}:${two(t.minute)}:00 GMT';
}

String feedXml(int i, int version) {
  final b = StringBuffer(
    '<?xml version="1.0"?><rss version="2.0"><channel><title>Perf $i</title>'
    '<description>d</description><image><url>https://img.example.com/$i.jpg</url></image>',
  );
  for (var e = 0; e < episodeCount(i); e++) {
    b.write(
      '<item><title>Episode $e of $i v$version</title><guid>g$i-$e</guid>'
      '<description>${'text ' * int.parse(Platform.environment['DESC'] ?? '40')}</description>'
      '<pubDate>${_pubDate(e)}</pubDate>'
      '<enclosure url="https://cdn.example.com/$i/$e.mp3" length="1000" type="audio/mpeg"/></item>',
    );
  }
  b.write('</channel></rss>');
  return b.toString();
}

void main() {
  const feeds = 170;
  var version = 1;

  DriftPodcastRepository repo(AppDatabase db) {
    final client = MockClient((request) async {
      final i = int.parse(request.url.pathSegments.last.split('.').first);
      return http.Response(
        feedXml(i, version),
        200,
        headers: {'content-type': 'application/rss+xml; charset=utf-8'},
      );
    });
    return DriftPodcastRepository(
      db,
      FeedFetcher(client: client, userAgent: 'test'),
    );
  }

  test(
    'first emission of the subscriptions stream, with and without a refresh',
    () async {
      final dir = await Directory.systemTemp.createTemp('first_emission');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      var db = AppDatabase(NativeDatabase.createInBackground(file));
      var r = repo(db);
      for (var i = 0; i < feeds; i += 4) {
        await Future.wait([
          for (var j = i; j < i + 4 && j < feeds; j++)
            r.subscribe(Uri.parse('https://h.example.com/$j.xml')),
        ]);
      }
      await db.close();

      Future<int> firstEmission(
        AppDatabase db,
        DriftPodcastRepository r,
      ) async {
        final sw = Stopwatch()..start();
        final list = await r.watchSubscriptions().first;
        final ms = sw.elapsedMilliseconds;
        print(
          '  first emission: $ms ms, ${list.length} podcasts, '
          '${list.fold<int>(0, (n, p) => n + p.episodes.length)} episodes',
        );
        return ms;
      }

      // Breakdown
      db = AppDatabase(NativeDatabase.createInBackground(file));
      var t = Stopwatch()..start();
      final rows = await db
          .customSelect('SELECT * FROM podcasts WHERE removed = 0')
          .get();
      print('breakdown podcasts query: ${t.elapsedMilliseconds} ms');
      t.reset();
      await db
          .customSelect(
            'SELECT feed_url, COUNT(*) AS n, MAX(rowid) AS top FROM episodes GROUP BY feed_url',
          )
          .get();
      print('breakdown signatures: ${t.elapsedMilliseconds} ms');
      t.reset();
      final eps = await (db.select(
        db.episodes,
      )..orderBy([(e) => OrderingTerm.asc(e.feedIndex)])).get();
      print(
        'breakdown episodes query (${eps.length} rows): ${t.elapsedMilliseconds} ms',
      );
      t.reset();
      final mapped = [for (final e in eps) episodeFromRow(e)];
      print(
        'breakdown episodeFromRow x${mapped.length} (UI isolate, blocks): ${t.elapsedMilliseconds} ms ${rows.length}',
      );
      await db.close();

      // Home's stream (T2b): cold, no refresh, then the full stream for contrast.
      db = AppDatabase(NativeDatabase.createInBackground(file));
      r = repo(db);
      var home = Stopwatch()..start();
      final homeList = await r.watchHomePodcasts().first;
      print(
        'H home stream first emission: ${home.elapsedMilliseconds} ms, '
        '${homeList.length} podcasts, '
        '${homeList.fold<int>(0, (n, p) => n + p.episodes.length)} episodes',
      );
      home.reset();
      await r.watchHomePodcasts().first;
      print('H home stream again: ${home.elapsedMilliseconds} ms');
      home.reset();
      final fullList = await r.watchSubscriptions().first;
      print(
        'H full stream after it: ${home.elapsedMilliseconds} ms, '
        '${fullList.fold<int>(0, (n, p) => n + p.episodes.length)} episodes',
      );
      await db.close();

      // A: cold, no refresh.
      db = AppDatabase(NativeDatabase.createInBackground(file));
      r = repo(db);
      print('A quiescent');
      await firstEmission(db, r);
      await firstEmission(db, r);
      await db.close();

      // B: refresh (changed feeds -> writes) started right before the listener.
      db = AppDatabase(NativeDatabase.createInBackground(file));
      r = repo(db);
      version = 2;
      print('B concurrent refreshAll (writes)');
      final sw = Stopwatch()..start();
      final refresh = r.refreshAll(onProgress: (p) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await firstEmission(db, r);
      await refresh;
      print('  refreshAll total: ${sw.elapsedMilliseconds} ms');
      await db.close();

      // C: refreshAll alone (no listener), changed feeds.
      db = AppDatabase(NativeDatabase.createInBackground(file));
      r = repo(db);
      version = 3;
      var sw2 = Stopwatch()..start();
      await r.refreshAll(onProgress: (p) {});
      print('C refreshAll alone: ${sw2.elapsedMilliseconds} ms');
      await db.close();

      // D: refreshAll with a live listener, the listener started at the same time.
      db = AppDatabase(NativeDatabase.createInBackground(file));
      r = repo(db);
      version = 4;
      sw2 = Stopwatch()..start();
      var emissions = 0;
      int? firstAt;
      int maxGap = 0;
      var last = 0;
      final sub = r.watchSubscriptions().listen((_) {
        emissions++;
        firstAt ??= sw2.elapsedMilliseconds;
      });
      final tick = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = sw2.elapsedMilliseconds;
        if (now - last > maxGap) maxGap = now - last;
        last = now;
      });
      await r.refreshAll(onProgress: (p) {});
      await Future<void>.delayed(const Duration(milliseconds: 500));
      tick.cancel();
      await sub.cancel();
      print(
        'D refreshAll + live listener: ${sw2.elapsedMilliseconds} ms, first emission at $firstAt ms, $emissions emissions, max event-loop gap $maxGap ms',
      );
      await db.close();
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: _skip,
  );

  test(
    'memory: three open listeners and two one-shot reads',
    () async {
      final dir = await Directory.systemTemp.createTemp('first_emission_mem');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      var db = AppDatabase(NativeDatabase.createInBackground(file));
      var r = repo(db);
      for (var i = 0; i < feeds; i += 4) {
        await Future.wait([
          for (var j = i; j < i + 4 && j < feeds; j++)
            r.subscribe(Uri.parse('https://h.example.com/$j.xml')),
        ]);
      }
      await db.close();
      db = AppDatabase(NativeDatabase.createInBackground(file));
      r = repo(db);
      int mb() => ProcessInfo.currentRss ~/ (1024 * 1024);
      print('MEM start: ${mb()} MB rss');
      final held = <List<Object?>>[];
      final subs = <StreamSubscription<Object?>>[];
      for (var l = 0; l < 3; l++) {
        subs.add(r.watchSubscriptions().listen(held.add));
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        print('MEM after listener ${l + 1}: ${mb()} MB rss');
      }
      final once = <Object?>[];
      for (var k = 0; k < 2; k++) {
        once.add(await r.watchSubscriptions().first);
        print('MEM with one-shot read ${k + 1} alive: ${mb()} MB rss');
      }
      print('MEM peak rss: ${ProcessInfo.maxRss ~/ (1024 * 1024)} MB');
      once.clear();
      for (final s in subs) {
        await s.cancel();
      }
      await db.close();
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: _skip,
  );

  test(
    'round 4: episode states first value with and without a full read, '
    'and the longest single query of the full read',
    () async {
      final dir = await Directory.systemTemp.createTemp('first_emission_r4');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      final seed = AppDatabase(NativeDatabase.createInBackground(file));
      await seedLibrary(
        seed,
        feeds: feeds,
        perFeed: 300,
        descriptionBytes: int.parse(Platform.environment['DESC'] ?? '40') * 5,
      );
      await seed.close();
      final timer = _QueryTimes();
      final db = AppDatabase(
        NativeDatabase.createInBackground(file).interceptWith(timer),
      );
      addTearDown(db.close);
      DriftPodcastRepository fresh() => DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient((_) async => throw StateError('offline')),
          userAgent: 'test',
        ),
      );
      final states = DriftEpisodeStateRepository(db);
      await states.watchAll().first;
      var sw = Stopwatch()..start();
      await states.watchAll().first;
      print('R4 states first value alone: ${sw.elapsedMilliseconds} ms');
      sw.reset();
      await fresh().watchSubscriptions().first;
      print(
        'R4 full read alone: ${sw.elapsedMilliseconds} ms, longest single '
        'episodes query ${timer.longestMs} ms (${timer.longestRows} rows)',
      );
      sw.reset();
      final full = fresh().watchSubscriptions().first;
      await Future<void>.delayed(const Duration(milliseconds: 15));
      final st = Stopwatch()..start();
      await states.watchAll().first;
      print(
        'R4 states first value during a full read: ${st.elapsedMilliseconds} ms',
      );
      await full;
      print('R4 that full read: ${sw.elapsedMilliseconds} ms');
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: _skip,
  );
}

/// The longest `episodes` select and its row count.
class _QueryTimes extends QueryInterceptor {
  int longestMs = 0;
  int longestRows = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    final sw = Stopwatch()..start();
    final result = await super.runSelect(executor, sql, args);
    if (sql.toUpperCase().contains('FROM "EPISODES"') &&
        sw.elapsedMilliseconds >= longestMs) {
      longestMs = sw.elapsedMilliseconds;
      longestRows = result.length;
    }
    return result;
  }
}
