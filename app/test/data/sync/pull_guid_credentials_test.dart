import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// S8 of `odd/tasks/build-22.md`, pull side: an item whose guid carries
/// credentials that an older or self-hosted server returns is ignored (the
/// device keeps its own state for it; a local queue entry stays).
const x = 'https://synthetic-user:synthetic-password@media.example/e';
final feed = Uri.parse('https://feeds.example/queue.xml');
final feedKey = feed.toString();

Future<Podcast> show(SyncDevice d) async =>
    (await d.podcasts.watchSubscriptions().first).single;

Future<void> add(SyncDevice d, String guid) async {
  final p = await show(d);
  await d.queue.addLast(p, p.episodes.singleWhere((e) => e.guid == guid));
}

Future<List<String>> local(SyncDevice d) async => [
  for (final row in await (d.db.select(
    d.db.queueItems,
  )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
    row.guid,
];

void main() {
  late DateTime now;
  late FakeSyncServer server;
  late SyncDevice a;

  setUp(() {
    now = syncEpoch;
    server = FakeSyncServer(clock: () => now);
    a = SyncDevice(
      server,
      feeds: {
        feedKey: ['A', x, 'B', 'C'],
      },
    );
  });

  void at(int seconds) =>
      now = a.now = syncEpoch.add(Duration(seconds: seconds));

  group('pulled items with credentials in the guid are ignored', () {
    test('episode state: the local progress stays', () async {
      await a.podcasts.subscribe(feed);
      await a.sync();
      await a.states.savePosition(feed, x, const Duration(seconds: 10));
      await a.sync();
      at(10);
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: x,
        positionMs: 30000,
        updatedAt: ms(now),
      );
      await a.sync();
      expect(await a.outbox(), isEmpty);
      expect(
        (await a.states.get(feed, x)).position,
        const Duration(seconds: 10),
      );
    });

    test(
      'archive, history, bookmark and transcript: nothing is stored',
      () async {
        await a.podcasts.subscribe(feed);
        await a.sync();
        at(10);
        final stamp = ms(now);
        server.seedEpisodeArchive(
          'u1',
          feedUrl: feedKey,
          guid: x,
          updatedAt: stamp,
        );
        server.seedHistory(
          'u1',
          feedUrl: feedKey,
          guid: x,
          listenedAt: stamp,
          updatedAt: stamp,
        );
        server.seedBookmark(
          'u1',
          id: 'bm-1',
          feedUrl: feedKey,
          guid: x,
          updatedAt: stamp,
        );
        server.seedGeneratedTranscript(
          'u1',
          feedUrl: feedKey,
          guid: x,
          sha256: 'a' * 64,
          updatedAt: stamp,
        );
        await a.sync();
        expect(await a.db.select(a.db.episodeArchive).get(), isEmpty);
        expect(await a.db.select(a.db.listeningHistory).get(), isEmpty);
        expect(await a.db.select(a.db.bookmarks).get(), isEmpty);
        expect(await a.db.select(a.db.generatedTranscripts).get(), isEmpty);
        expect(await a.outbox(), isEmpty);
      },
    );

    test('queue: the remote entry is dropped, the local one stays', () async {
      await a.podcasts.subscribe(feed);
      await a.sync();
      await add(a, x);
      await add(a, 'A');
      await a.sync();
      at(10);
      server.seedQueue(
        'u1',
        items: [(feedKey, 'B'), (feedKey, x), (feedKey, 'C')],
        updatedAt: ms(now),
      );
      await a.sync();
      expect(await local(a), ['B', 'C', x]);
      expect(await a.outbox(), isEmpty);
    });
  });
}
