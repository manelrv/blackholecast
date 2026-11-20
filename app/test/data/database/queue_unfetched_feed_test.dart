import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// T5: queue rows of a feed this device has not fetched yet (they came from
/// another device) survive writes; rows of a fetched feed that lack the
/// episode, or of a removed one, are still dropped.
void main() {
  late AppDatabase db;
  late DriftQueueRepository queue;
  late DriftPodcastRepository podcasts;
  late Podcast alpha;

  final alphaUrl = Uri.parse('https://a.example.com/feed');
  const remote = 'https://remote.example.com/feed';

  http.Response feed(String title, List<String> guids) => http.Response(
    '<?xml version="1.0"?><rss version="2.0"><channel><title>$title</title>'
    '${[for (final g in guids) '<item><title>$g</title><guid>$g</guid>'
          '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/>'
          '</item>'].join()}</channel></rss>',
    200,
    headers: {'content-type': 'application/rss+xml; charset=utf-8'},
  );

  Map<String, List<String>> feeds = {};

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    feeds = {
      'https://a.example.com/feed': ['a1', 'a2', 'a3'],
      remote: ['r1', 'r2'],
    };
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (request) async =>
              feed(request.url.host, feeds[request.url.toString()] ?? const []),
        ),
        userAgent: 'test',
      ),
    );
    queue = DriftQueueRepository(db);
    alpha = await podcasts.subscribe(alphaUrl);
  });
  tearDown(() => db.close());

  Future<void> seedRow(String feedUrl, String guid, int position) => db
      .into(db.queueItems)
      .insert(
        QueueItemsCompanion.insert(
          feedUrl: feedUrl,
          guid: guid,
          position: position,
          addedAt: DateTime.utc(2026, 5, 1),
        ),
      );

  Future<List<(String, int)>> rows() async => [
    for (final r in await (db.select(
      db.queueItems,
    )..orderBy([(t) => OrderingTerm.asc(t.position)])).get())
      (r.guid, r.position),
  ];

  Future<List<String>> shown() async => [
    for (final e in await queue.watch().first) e.episode.guid,
  ];

  Future<void> addUnfetchedPodcastRow() => db
      .into(db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: remote,
          title: 'Remote',
          type: 'episodic',
          addedAt: DateTime.utc(2026, 5, 1),
          updatedAt: DateTime.utc(2026, 5, 1),
          deviceId: 'other',
        ),
      );

  test('rows of a podcast that was never fetched survive a write', () async {
    await addUnfetchedPodcastRow();
    await seedRow(remote, 'r1', 0);
    await queue.addLast(alpha, alpha.episodes.first);
    expect(await rows(), [('r1', 0), ('a1', 1)]);
    expect(await shown(), ['a1']);
  });

  test('rows of a feed with no podcast row survive a write', () async {
    await seedRow(remote, 'r1', 0);
    await queue.addLast(alpha, alpha.episodes.first);
    expect(await rows(), [('r1', 0), ('a1', 1)]);
  });

  test('they show once the feed is stored', () async {
    await addUnfetchedPodcastRow();
    await seedRow(remote, 'r2', 0);
    expect(await shown(), isEmpty);
    await podcasts.refresh(Uri.parse(remote));
    expect(await shown(), ['r2']);
  });

  test(
    'after the fetch, a GUID the feed lacks is dropped on the next write',
    () async {
      await addUnfetchedPodcastRow();
      await seedRow(remote, 'gone', 0);
      await seedRow(remote, 'r1', 1);
      await podcasts.refresh(Uri.parse(remote));
      expect(await shown(), ['r1']);
      await queue.addLast(alpha, alpha.episodes.first);
      expect(await rows(), [('r1', 0), ('a1', 1)]);
    },
  );

  test('a fetched feed that is empty drops its rows', () async {
    feeds[remote] = [];
    await addUnfetchedPodcastRow();
    await seedRow(remote, 'r1', 0);
    await podcasts.refresh(Uri.parse(remote));
    await queue.addLast(alpha, alpha.episodes.first);
    expect(await rows(), [('a1', 0)]);
  });

  test('rows of a removed subscription are dropped', () async {
    await addUnfetchedPodcastRow();
    await (db.update(db.podcasts)..where((p) => p.feedUrl.equals(remote)))
        .write(const PodcastsCompanion(removed: Value(true)));
    await seedRow(remote, 'r1', 0);
    await queue.addLast(alpha, alpha.episodes.first);
    expect(await rows(), [('a1', 0)]);
  });

  test(
    'move uses the positions of what is shown and keeps hidden rows',
    () async {
      await addUnfetchedPodcastRow();
      await seedRow('https://a.example.com/feed', 'a1', 0);
      await seedRow(remote, 'r1', 1);
      await seedRow('https://a.example.com/feed', 'a2', 2);
      await seedRow('https://a.example.com/feed', 'a3', 3);
      expect(await shown(), ['a1', 'a2', 'a3']);
      await queue.move(0, 2);
      expect(await shown(), ['a2', 'a3', 'a1']);
      expect((await rows()).map((r) => r.$1), ['a2', 'r1', 'a3', 'a1']);
      expect((await rows()).map((r) => r.$2), [0, 1, 2, 3]);
      await expectLater(queue.move(0, 3), throwsRangeError);
      await expectLater(queue.move(3, 0), throwsRangeError);
    },
  );

  test('takeFirst returns the first shown row and keeps hidden ones', () async {
    await addUnfetchedPodcastRow();
    await seedRow(remote, 'r1', 0);
    await seedRow('https://a.example.com/feed', 'a2', 1);
    expect((await queue.takeFirst())!.episode.guid, 'a2');
    expect(await rows(), [('r1', 0)]);
  });
}
