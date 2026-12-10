import 'package:blackholecast/domain/listening_stats.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  final key = feed.toString();

  late FakeSyncServer server;
  late SyncDevice a;

  setUp(() async {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server, start: DateTime(2026, 5, 1, 23, 59, 50));
    await a.podcasts.subscribe(feed);
    await a.sync();
  });

  void seed(String guid, int offsetMs) {
    server.seedEpisodeState(
      'u1',
      feedUrl: key,
      guid: guid,
      updatedAt: ms(a.now) + offsetMs,
    );
  }

  test('S3: an ahead sync stamp does not move events to tomorrow', () async {
    seed('g1', 30000);
    await a.sync();
    await a.states.markPlayed(feed, 'g1');
    final p = (await a.podcasts.watchSubscriptions().first).single;
    await a.history.record(p, p.episodes.first);
    final state = await a.db.select(a.db.episodeStates).getSingle();
    final history = await a.db.select(a.db.listeningHistory).getSingle();
    final midnight = DateTime(2026, 5, 2);
    expect([
      state.playedAt!,
      history.listenedAt,
    ], everyElement(predicate<DateTime>((at) => at.isBefore(midnight))));
  });

  test('S3: a near-edge row does not cost another row its bulk edit', () async {
    seed('g1', 119999);
    seed('g2', 0);
    await a.sync();
    await a.states.markPlayedMany(feed, ['g1', 'g2']);
    await a.sync();
    await a.sync();
    expect(await a.outbox(), isEmpty);
    expect(server.episodeState('u1', key, 'g2')!['played'], isTrue);
  });

  test(
    'S1/S2: after clamp rebase, a local edit still beats a pulled row',
    () async {
      final t = ms(a.now);
      seed('g1', 30000);
      await a.sync();
      await a.db.setLastStamp(t + const Duration(days: 1).inMilliseconds);
      await a.states.savePosition(feed, 'g2', const Duration(seconds: 1));
      await a.sync();
      expect(await a.db.lastStamp(), t);

      await a.states.savePosition(feed, 'g1', const Duration(seconds: 9));
      await a.sync();
      await a.sync();
      expect(await a.outbox(), isEmpty);
      final item = server.episodeState('u1', key, 'g1')!;
      expect(item['updated_at'], t + 30001);
      expect(item['position_ms'], 9000);
    },
  );

  test(
    'S3: an ahead history row does not cost another row its tombstone',
    () async {
      final t = ms(a.now);
      server.seedHistory(
        'u1',
        feedUrl: key,
        guid: 'g1',
        listenedAt: t,
        updatedAt: t + 120000,
      );
      // Adapted: seedHistory needs listenedAt for g2.
      server.seedHistory('u1', feedUrl: key, guid: 'g2', listenedAt: t);
      await a.sync();
      expect(await a.history.clear(), 2);
      await a.sync();
      await a.sync();
      expect(await a.outbox(), isEmpty);
      expect(server.history('u1', key, 'g2')!['removed'], isTrue);
    },
  );

  test('S3: a near-edge statistics row does not cost another row its '
      'update', () async {
    final t = ms(a.now);
    final id = await a.db.deviceId();
    server.seedListeningStat(
      'u1',
      day: '2026-05-01',
      feedUrl: key,
      deviceId: id,
      listenedMs: 1000,
      updatedAt: t + 120000,
    );
    server.seedListeningStat(
      'u1',
      day: '2026-05-02',
      feedUrl: key,
      deviceId: id,
      listenedMs: 1000,
      updatedAt: t,
    );
    await a.sync();
    await a.stats.add([
      StatsIncrement(
        day: '2026-05-01',
        feedUrl: feed,
        listened: const Duration(seconds: 4),
      ),
      StatsIncrement(
        day: '2026-05-02',
        feedUrl: feed,
        listened: const Duration(seconds: 4),
      ),
    ]);
    await a.sync();
    await a.sync();
    expect(await a.outbox(), isEmpty);
    expect(
      server.listeningStat('u1', '2026-05-02', key, id)!['listened_ms'],
      5000,
    );
  });

  test('S3: an unsubscribe with a near-edge subscription still delivers the '
      'queue change', () async {
    final p = (await a.podcasts.watchSubscriptions().first).single;
    await a.queue.addLast(p, p.episodes.first);
    await a.sync();
    expect(server.queue('u1')!['items'], isNotEmpty);
    server.seedSubscription('u1', feedUrl: key, updatedAt: ms(a.now) + 120000);
    await a.sync();
    await a.podcasts.unsubscribe(feed);
    await a.sync();
    await a.sync();
    expect(await a.outbox(), isEmpty);
    expect(server.queue('u1')!['items'], isEmpty);
  });
}
