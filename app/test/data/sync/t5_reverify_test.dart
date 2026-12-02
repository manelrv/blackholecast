// Verifier probes of T5 round 2 (L17 redesign re-verified): the deadlock on
// the cached device id, the queue projection and the removed podcasts, and
// the stamp floor.
import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:drift/drift.dart' show ApplyInterceptor, OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../account/account_test_support.dart';
import '../../support/fake_sync_server.dart';
import '../../support/select_gate.dart';
import '../../support/sync_device.dart';

void main() {
  late FakeSyncServer server;
  late SyncDevice device;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final t0 = ms(syncEpoch);

  setUp(() {
    server = FakeSyncServer(clock: () => device.now);
    device = SyncDevice(server);
  });

  Future<List<String>> queueGuids() async => [
    for (final r in await (device.db.select(
      device.db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
      r.guid,
  ];

  Future<void> insertQueue(
    String feedUrl,
    List<String> guids, {
    required DateTime stamp,
    String deviceId = 'd',
  }) async {
    await device.db.batch((b) {
      b.insertAll(device.db.queueItems, [
        for (final (i, g) in guids.indexed)
          QueueItemsCompanion.insert(
            feedUrl: feedUrl,
            guid: g,
            position: i,
            addedAt: syncEpoch,
          ),
      ]);
    });
    await device.db
        .into(device.db.queueMeta)
        .insertOnConflictUpdate(
          QueueMetaCompanion.insert(
            id: const Value(1),
            updatedAt: stamp,
            deviceId: deviceId,
          ),
        );
  }

  group('1: the cached device id', () {
    test('a first sync racing a first local write does not deadlock', () async {
      final gate = SelectGate();
      final gated = SyncDevice(
        server,
        executor: NativeDatabase.memory().interceptWith(gate),
      );
      // Hold the first statement of the request builder (it reads the
      // outbox inside its transaction) ...
      gate.match = (sql, _) => sql.contains('FROM "sync_outbox"');
      final run = gated.engine.run();
      await gate.entered.future.timeout(const Duration(seconds: 5));
      // ... and let the very first local write ask for the device id now.
      final write = gated.states.markPlayed(feed, 'g1');
      await pumpEventQueue();
      gate.release.complete();
      await Future.wait([run, write]).timeout(const Duration(seconds: 10));
      expect(await gated.db.select(gated.db.episodeStates).get(), hasLength(1));
    });
  });

  group('2: the fence', () {
    test(
      'a sign-out during a commit waits for it; the run then writes no more',
      () async {
        final gate = SelectGate();
        final gated = SyncDevice(
          server,
          executor: NativeDatabase.memory().interceptWith(gate),
        );
        final h = Harness(
          MockClient((_) async => http.Response('', 204)),
          session: storedSession(),
        );
        final engine = gated.engineWith(
          credentials: () async {
            final c = await h.auth.credentials();
            return (
              accessToken: FakeSyncServer.tokenFor(c.userId),
              userId: c.userId,
              generation: c.generation,
            );
          },
          commit: h.auth.commit,
        );
        server.seedSubscription(
          'u1',
          feedUrl: 'https://remote.example.com/feed',
          updatedAt: t0 + 5,
        );
        await gated.states.markPlayed(feed, 'g1');
        // Hold the apply transaction (the second whole read of the outbox:
        // the plan reads it all, the apply reads it all) mid-body. The
        // generated transcript reads are filtered by kind and not counted.
        var reads = 0;
        gate.match = (sql, _) =>
            sql.contains('FROM "sync_outbox"') &&
            !sql.contains('WHERE') &&
            ++reads == 2;
        final outcome = engine.run().then<Object?>(
          (_) => null,
          onError: (Object e) => e,
        );
        await gate.entered.future.timeout(const Duration(seconds: 5));
        final out = h.auth.signOutLocally();
        await pumpEventQueue();
        expect(h.store.session, isNotNull, reason: 'the commit is still open');
        gate.release.complete();
        expect(await outcome, isA<Object>());
        await out;
        expect(h.store.session, isNull);
        // The page that was being committed landed; nothing after it did.
        expect(await gated.db.select(gated.db.podcasts).get(), hasLength(1));
        expect(
          await gated.outbox(),
          isNotEmpty,
          reason: 'the clean-up was refused',
        );
        expect(await gated.setting('sync_last_synced_at'), isNull);
      },
    );

    test(
      'the cleanup of a remote tombstone cannot interleave with a resubscribe',
      () async {
        await device.podcasts.subscribe(feed);
        await device.sync();
        final gate = Completer<void>();
        device.downloads.deletePodcastGate = gate.future;
        server.seedSubscription(
          'u1',
          feedUrl: feedKey,
          removed: true,
          updatedAt: t0 + 60000,
        );
        final events = <String>[];
        final run = device.sync().then((_) => events.add('sync done'));
        await pumpEventQueue();
        expect(device.downloads.deletePodcastCalls, [
          feed,
        ], reason: 'cleanup started');
        final resubscribe = device.podcasts
            .subscribe(feed)
            .then((_) => events.add('resubscribed'));
        await pumpEventQueue();
        expect(
          events,
          isNot(contains('resubscribed')),
          reason: 'it waits for the feed lock',
        );
        gate.complete();
        await Future.wait([run, resubscribe]);
        expect(await device.podcasts.watchSubscriptions().first, hasLength(1));
        expect(device.downloads.deletePodcastCalls, [
          feed,
        ], reason: 'the new subscription keeps its downloads');
      },
    );
  });

  group('3: the queue', () {
    test(
      'a stale enqueue cannot play an episode after its remote tombstone',
      () async {
        final podcast = await device.podcasts.subscribe(feed);
        await device.sync();
        server.seedSubscription(
          'u1',
          feedUrl: feedKey,
          removed: true,
          updatedAt: t0 + 60000,
        );
        await device.sync();
        await device.queue.addLast(podcast, podcast.episodes.first);
        expect(await device.queue.watch().first, isEmpty);
        expect(await device.queue.takeFirst(), isNull);
        expect(await device.db.select(device.db.queueItems).get(), isEmpty);
      },
    );

    test('rows of a removed podcast are pruned whether or not the episode is stored', () async {
      final podcast = await device.podcasts.subscribe(feed);
      await device.queue.addLast(podcast, podcast.episodes.first);
      await device.db.customStatement(
        "UPDATE podcasts SET removed = 1 WHERE feed_url = '$feedKey'",
      );
      expect(await device.db.select(device.db.episodes).get(), isNotEmpty);
      expect(await device.queue.watch().first, isEmpty);
      await device.queue.clear(); // any write prunes them
      expect(await device.db.select(device.db.queueItems).get(), isEmpty);
    });

    test('entry 501 survives a winning remote queue', () async {
      const q = 'https://q.example.com/feed';
      await insertQueue(q, [
        for (var i = 0; i < 501; i++) 'g$i',
      ], stamp: syncEpoch.subtract(const Duration(hours: 1)));
      server.seedQueue(
        'u1',
        items: [(q, 'r1'), (q, 'r2')],
        updatedAt: t0 + 5000,
        deviceId: 'other',
      );
      await device.sync();
      expect(await queueGuids(), ['r1', 'r2', 'g500']);
      expect(await device.engine.queueNotFullySynced(), isTrue);
      // The first push carried the first 500 only.
      final pushed = server.requests.first['changes'] as Map;
      expect((pushed['queue'] as Map)['items'] as List, hasLength(500));
    });

    test(
      'the warning stays while a tail exists and goes when it is gone',
      () async {
        const q = 'https://q.example.com/feed';
        await insertQueue(q, [
          for (var i = 0; i < 501; i++) 'g$i',
        ], stamp: syncEpoch);
        await device.sync();
        expect(await device.engine.queueNotFullySynced(), isTrue);
        await device.db.customStatement(
          "DELETE FROM queue_items WHERE guid = 'g500'",
        );
        expect(await device.engine.queueNotFullySynced(), isFalse);
      },
    );

    test('the byte limit keeps the overflow tail local too', () async {
      final q = 'https://q.example.com/${'f' * 1500}';
      final guids = [for (var i = 0; i < 400; i++) '${'g' * 900}$i'];
      await insertQueue(
        q,
        guids,
        stamp: syncEpoch.subtract(const Duration(hours: 1)),
      );
      server.seedQueue(
        'u1',
        items: [(q, 'r1')],
        updatedAt: t0 + 5000,
        deviceId: 'other',
      );
      await device.sync();
      final pushed =
          ((server.requests.first['changes'] as Map)['queue'] as Map)['items']
              as List;
      expect(pushed.length, lessThan(400));
      final kept = await queueGuids();
      expect(kept.first, 'r1');
      expect(kept.length, 1 + (400 - pushed.length));
      expect(kept.skip(1), guids.skip(pushed.length));
      expect(await device.engine.queueNotFullySynced(), isTrue);
    });

    test('invalid entries and the tail both stay, in order', () async {
      const q = 'https://q.example.com/feed';
      final long = 'https://long.example.com/${'a' * 2100}';
      await insertQueue(q, [
        'a',
        'b',
      ], stamp: syncEpoch.subtract(const Duration(hours: 1)));
      await device.db
          .into(device.db.queueItems)
          .insert(
            QueueItemsCompanion.insert(
              feedUrl: long,
              guid: 'x',
              position: 2,
              addedAt: syncEpoch,
            ),
          );
      server.seedQueue(
        'u1',
        items: [(q, 'r1')],
        updatedAt: t0 + 5000,
        deviceId: 'other',
      );
      await device.sync();
      expect(await queueGuids(), ['r1', 'x']);
    });
  });

  group('6: the stamp floor', () {
    test(
      'a skipped item does not pin later stamps after the clock is corrected',
      () async {
        final ahead = SyncDevice(
          FakeSyncServer(clock: () => syncEpoch),
          start: syncEpoch.add(const Duration(days: 1)),
        );
        // Cannot be sent (GUID over the limit), stamped a day ahead.
        await ahead.states.markPlayed(feed, 'g' * 1100);
        await ahead.settings.setSkipBack(10);
        await ahead.sync();
        await ahead.settings.setSkipBack(15);
        final stamp = await ahead.db.select(ahead.db.settingStamps).getSingle();
        expect(
          stamp.updatedAt.toUtc().difference(syncEpoch),
          lessThan(const Duration(minutes: 1)),
        );
      },
    );
  });
}
