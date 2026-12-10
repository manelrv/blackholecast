import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/queue_repository_contract.dart';

String _feedXml(Podcast p) {
  final items = [
    for (final e in p.episodes)
      '<item><title>${e.title}</title><guid>${e.guid}</guid>'
          '<enclosure url="${e.enclosure.url}" type="audio/mpeg"/></item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0" '
      'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>'
      '<title>${p.title}</title>'
      '${p.author == null ? '' : '<itunes:author>${p.author}</itunes:author>'}'
      '$items</channel></rss>';
}

/// Stores [podcasts] through the real subscribe path (fetch mocked).
Future<DriftPodcastRepository> subscribeAll(
  AppDatabase db,
  List<Podcast> podcasts, {
  DateTime Function()? clock,
}) async {
  final client = MockClient((request) async {
    final key = normalizeFeedUrl(request.url);
    final podcast = podcasts.firstWhere(
      (p) => normalizeFeedUrl(p.feedUrl) == key,
    );
    return http.Response(
      _feedXml(podcast),
      200,
      headers: {'content-type': 'application/rss+xml; charset=utf-8'},
    );
  });
  final repository = DriftPodcastRepository(
    db,
    FeedFetcher(client: client, userAgent: 'test'),
    clock: clock,
  );
  for (final p in podcasts) {
    await repository.subscribe(p.feedUrl);
  }
  return repository;
}

void main() {
  group('DriftQueueRepository follows the QueueRepository contract', () {
    queueRepositoryContract((podcasts) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await subscribeAll(db, podcasts);
      return DriftQueueRepository(db);
    });
  });

  group('persistence', () {
    late AppDatabase db;
    late DriftQueueRepository queue;
    late DriftPodcastRepository podcasts;
    late DateTime now;
    late Episode a1, a2, a3, b1;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      now = DateTime.utc(2026, 5, 1, 8);
      podcasts = await subscribeAll(db, [
        contractAlpha,
        contractBravo,
      ], clock: () => now);
      queue = DriftQueueRepository(db, clock: () => now);
      [a1, a2, a3] = contractAlpha.episodes;
      b1 = contractBravo.episodes.first;
    });
    tearDown(() => db.close());

    Future<List<(String, int)>> rows() async =>
        (await (db.select(
              db.queueItems,
            )..orderBy([(t) => OrderingTerm.asc(t.position)])).get())
            .map((r) => (r.guid, r.position))
            .toList();

    Future<(DateTime, String)?> stamp() async {
      final all = await db.select(db.queueMeta).get();
      if (all.isEmpty) return null;
      expect(all, hasLength(1));
      expect(all.single.id, 1);
      return (all.single.updatedAt.toUtc(), all.single.deviceId);
    }

    Future<List<String>> guids() async => [
      for (final e in await queue.watch().first) e.episode.guid,
    ];

    test('positions are 0..n-1 after every kind of change', () async {
      await queue.addLast(contractAlpha, a1);
      await queue.addLast(contractAlpha, a2);
      await queue.playNext(contractBravo, b1);
      expect(await rows(), [('b1', 0), ('a1', 1), ('a2', 2)]);
      await queue.move(2, 0);
      expect(await rows(), [('a2', 0), ('b1', 1), ('a1', 2)]);
      await queue.remove(contractBravo, b1);
      expect(await rows(), [('a2', 0), ('a1', 1)]);
      await queue.takeFirst();
      expect(await rows(), [('a1', 0)]);
    });

    test('nothing is stamped before the first change', () async {
      expect(await stamp(), isNull);
    });

    test('every write stamps updated_at (UTC) and device_id', () async {
      final device = await db.deviceId();
      await queue.addLast(contractAlpha, a1);
      await queue.addLast(contractAlpha, a2);
      final writes = <(String, Future<void> Function())>[
        ('addLast', () => queue.addLast(contractAlpha, a3)),
        ('playNext', () => queue.playNext(contractBravo, b1)),
        ('move', () => queue.move(0, 1)),
        ('remove', () => queue.remove(contractAlpha, a1)),
        ('takeFirst', () => queue.takeFirst()),
        ('clear', () => queue.clear()),
      ];
      for (final (name, write) in writes) {
        now = now.add(const Duration(minutes: 1));
        await write();
        expect(await stamp(), (now, device), reason: name);
      }
    });

    test('emptying the queue still stamps the change', () async {
      await queue.addLast(contractAlpha, a1);
      now = now.add(const Duration(hours: 1));
      await queue.clear();
      expect(await stamp(), (now, await db.deviceId()));
      expect(await rows(), isEmpty);
    });

    test('calls that change nothing do not stamp', () async {
      await queue.clear();
      expect(await queue.takeFirst(), isNull);
      await queue.remove(contractAlpha, a1);
      expect(await stamp(), isNull);

      await queue.addLast(contractAlpha, a1);
      final stamped = await stamp();
      now = now.add(const Duration(hours: 1));
      await queue.move(0, 0);
      await queue.remove(contractAlpha, a2);
      expect(await stamp(), stamped);
    });

    test('a rejected move changes neither rows nor stamp', () async {
      await queue.addLast(contractAlpha, a1);
      final before = await stamp();
      now = now.add(const Duration(hours: 1));
      await expectLater(queue.move(0, 5), throwsRangeError);
      expect(await rows(), [('a1', 0)]);
      expect(await stamp(), before);
    });

    test('added_at is the time of the add; re-adding refreshes it', () async {
      await queue.addLast(contractAlpha, a1);
      now = now.add(const Duration(minutes: 5));
      await queue.addLast(contractAlpha, a2);
      var items = await db.select(db.queueItems).get();
      expect(
        {for (final i in items) i.guid: i.addedAt.toUtc()},
        {
          'a1': DateTime.utc(2026, 5, 1, 8),
          'a2': DateTime.utc(2026, 5, 1, 8, 5),
        },
      );
      now = now.add(const Duration(minutes: 5));
      await queue.addLast(contractAlpha, a1);
      items = await db.select(db.queueItems).get();
      expect(
        items.singleWhere((i) => i.guid == 'a1').addedAt.toUtc(),
        DateTime.utc(2026, 5, 1, 8, 10),
      );
    });

    test('rows are keyed by the normalized feed URL', () async {
      await queue.addLast(contractAlpha, a1);
      final row = (await db.select(db.queueItems).get()).single;
      expect(row.feedUrl, normalizeFeedUrl(contractAlpha.feedUrl).toString());
    });

    test('an episode that is not stored is ignored', () async {
      final ghost = Episode(
        guid: 'ghost',
        title: 'Ghost',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/g.mp3')),
      );
      await queue.addLast(contractAlpha, ghost);
      await queue.playNext(contractAlpha, ghost);
      expect(await rows(), isEmpty);
      expect(await stamp(), isNull);
    });

    test('an episode that left the feed is hidden and skipped', () async {
      await queue.addLast(contractAlpha, a1);
      await queue.addLast(contractAlpha, a2);
      await queue.addLast(contractAlpha, a3);
      await (db.delete(db.episodes)..where((e) => e.guid.equals('a1'))).go();
      expect(await guids(), ['a2', 'a3']);
      expect((await queue.takeFirst())!.episode.guid, 'a2');
      expect(await guids(), ['a3']);
    });

    Future<void> dropEpisodes(List<String> guids) =>
        (db.delete(db.episodes)..where((e) => e.guid.isIn(guids))).go();

    test(
      'removing an episode that left the feed renumbers and stamps',
      () async {
        await queue.addLast(contractAlpha, a1);
        await queue.addLast(contractAlpha, a2);
        await dropEpisodes(['a1']);
        now = now.add(const Duration(hours: 1));
        await queue.remove(contractAlpha, a1);
        expect(await rows(), [('a2', 0)]);
        expect(await stamp(), (now, await db.deviceId()));
      },
    );

    test('any write that drops orphans renumbers and stamps', () async {
      await queue.addLast(contractAlpha, a1);
      await queue.addLast(contractAlpha, a2);
      await queue.addLast(contractAlpha, a3);
      await dropEpisodes(['a1']);
      now = now.add(const Duration(hours: 1));
      await queue.move(0, 0);
      expect(await rows(), [('a2', 0), ('a3', 1)]);
      expect(await stamp(), (now, await db.deviceId()));
    });

    test('clearing a queue of only orphans stamps the change', () async {
      await queue.addLast(contractAlpha, a1);
      await queue.addLast(contractAlpha, a2);
      final before = await stamp();
      await dropEpisodes(['a1', 'a2']);
      now = now.add(const Duration(hours: 1));
      await queue.clear();
      expect(await rows(), isEmpty);
      expect(await stamp(), (now, await db.deviceId()));
      expect(before!.$1, isNot(now));
    });

    test('a failing write rolls the orphan cleanup back too', () async {
      await queue.addLast(contractAlpha, a1);
      await queue.addLast(contractAlpha, a2);
      await dropEpisodes(['a1']);
      await expectLater(queue.move(0, 5), throwsRangeError);
      expect(await rows(), [('a1', 0), ('a2', 1)]);
    });

    test(
      'unsubscribe removes that podcast from the queue and stamps',
      () async {
        await queue.addLast(contractAlpha, a1);
        await queue.addLast(contractBravo, b1);
        await queue.addLast(contractAlpha, a2);
        now = now.add(const Duration(hours: 1));
        await podcasts.unsubscribe(contractAlpha.feedUrl);
        expect(await guids(), ['b1']);
        expect(await rows(), [('b1', 0)]);
        // The tombstone has the clock; the queue its own stamp, 1 ms after.
        expect(await stamp(), (
          now.add(const Duration(milliseconds: 1)),
          await db.deviceId(),
        ));
      },
    );

    test('unsubscribe still sets the tombstone and keeps episodes', () async {
      await queue.addLast(contractAlpha, a1);
      await podcasts.unsubscribe(contractAlpha.feedUrl);
      final key = normalizeFeedUrl(contractAlpha.feedUrl).toString();
      final row = await (db.select(
        db.podcasts,
      )..where((p) => p.feedUrl.equals(key))).getSingle();
      expect(row.removed, isTrue);
      expect(
        await (db.select(
          db.episodes,
        )..where((e) => e.feedUrl.equals(key))).get(),
        hasLength(3),
      );
    });

    test(
      'unsubscribing a podcast with nothing queued keeps the stamp',
      () async {
        await queue.addLast(contractBravo, b1);
        final before = await stamp();
        now = now.add(const Duration(hours: 1));
        await podcasts.unsubscribe(contractAlpha.feedUrl);
        expect(await rows(), [('b1', 0)]);
        expect(await stamp(), before);
      },
    );

    test('unsubscribe uses the normalized feed URL', () async {
      await queue.addLast(contractAlpha, a1);
      await podcasts.unsubscribe(Uri.parse('HTTPS://Example.com/alpha.xml'));
      expect(await rows(), isEmpty);
    });
  });
}
