// Verifier scenarios of T5 round 3 (L18): queue entries that were never
// uploaded stay local across any number of remote queues, until they are
// acknowledged, removed or pruned by a tombstone.
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

void main() {
  late FakeSyncServer server;
  late SyncDevice device;

  const q = 'https://q.example.com/feed';
  const t = 'https://t.example.com/feed';
  final t0 = ms(syncEpoch);

  setUp(() {
    server = FakeSyncServer(clock: () => device.now);
    device = SyncDevice(server);
  });

  Future<List<String>> guids() async => [
    for (final r in await (device.db.select(
      device.db.queueItems,
    )..orderBy([(x) => OrderingTerm.asc(x.position)])).get())
      r.guid,
  ];

  Future<void> localQueue(
    List<(String, String)> entries, {
    DateTime? stamp,
  }) async {
    await device.db.batch((b) {
      b.insertAll(device.db.queueItems, [
        for (final (i, (f, g)) in entries.indexed)
          QueueItemsCompanion.insert(
            feedUrl: f,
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
            updatedAt: stamp ?? syncEpoch.subtract(const Duration(hours: 1)),
            deviceId: 'd',
          ),
        );
  }

  Future<void> podcastRow(String url) => device.db
      .into(device.db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: url,
          title: url,
          type: 'episodic',
          addedAt: syncEpoch,
          updatedAt: syncEpoch.subtract(const Duration(hours: 2)),
          deviceId: 'd',
        ),
      );

  group('A: retained entries persist across remote queues', () {
    test(
      'a second remote queue still keeps the entry that never left',
      () async {
        await localQueue([for (var i = 1; i <= 501; i++) (q, 'g$i')]);
        server.seedQueue(
          'u1',
          items: [(q, 'r1')],
          updatedAt: t0 + 5000,
          deviceId: 'other',
        );
        await device.sync();
        expect(await guids(), ['r1', 'g501']);

        server.seedQueue(
          'u1',
          items: [(q, 'r2')],
          updatedAt: t0 + 9000,
          deviceId: 'other',
        );
        await device.sync();
        expect(await guids(), ['r2', 'g501']);
        expect(await device.engine.queueNotFullySynced(), isTrue);
        // It was never uploaded.
        final uploaded = server.queue('u1')!['items'] as List;
        expect(uploaded.map((i) => (i as Map)['guid']), ['r2']);
      },
    );

    test(
      'a third and a fourth keep it too, in local order after the remote',
      () async {
        await localQueue([for (var i = 1; i <= 502; i++) (q, 'g$i')]);
        for (final (n, stamp) in [(1, 5000), (2, 9000), (3, 12000)]) {
          server.seedQueue(
            'u1',
            items: [(q, 'r$n')],
            updatedAt: t0 + stamp,
            deviceId: 'other',
          );
          await device.sync();
          expect(await guids(), ['r$n', 'g501', 'g502']);
        }
      },
    );

    test(
      'the notice goes when a tombstone removes the last retained row',
      () async {
        await podcastRow(q);
        await podcastRow(t);
        await localQueue([
          for (var i = 1; i <= 500; i++) (q, 'g$i'),
          (t, 'tail'),
        ]);
        server.seedQueue(
          'u1',
          items: [(q, 'r1')],
          updatedAt: t0 + 5000,
          deviceId: 'other',
        );
        await device.sync();
        expect(await guids(), ['r1', 'tail']);
        expect(await device.engine.queueNotFullySynced(), isTrue);

        server.seedSubscription(
          'u1',
          feedUrl: t,
          removed: true,
          updatedAt: t0 + 60000,
        );
        await device.sync();
        expect(await guids(), ['r1']);
        expect(await device.engine.queueNotFullySynced(), isFalse);
      },
    );

    test('removing it locally ends the notice', () async {
      await localQueue([for (var i = 1; i <= 501; i++) (q, 'g$i')]);
      server.seedQueue(
        'u1',
        items: [(q, 'r1')],
        updatedAt: t0 + 5000,
        deviceId: 'other',
      );
      await device.sync();
      expect(await device.engine.queueNotFullySynced(), isTrue);
      await device.db.customStatement(
        "DELETE FROM queue_items WHERE guid = 'g501'",
      );
      expect(await device.engine.queueNotFullySynced(), isFalse);
      // And a later remote queue no longer brings it back.
      server.seedQueue(
        'u1',
        items: [(q, 'r2')],
        updatedAt: t0 + 9000,
        deviceId: 'other',
      );
      await device.sync();
      expect(await guids(), ['r2']);
    });

    test(
      'a push that carries it whole clears the notice only once acknowledged',
      () async {
        await localQueue([for (var i = 1; i <= 501; i++) (q, 'g$i')]);
        server.seedQueue(
          'u1',
          items: [(q, 'r1')],
          updatedAt: t0 + 5000,
          deviceId: 'other',
        );
        await device.sync();
        expect(await guids(), ['r1', 'g501']);

        // The user edits the queue (later than the remote one): the next
        // push carries [g501] and fits.
        device.now = device.now.add(const Duration(seconds: 30));
        await device.db.transaction(() async {
          await device.db.customStatement(
            "DELETE FROM queue_items WHERE guid = 'r1'",
          );
          await device.db.renumberQueue();
          await device.db.stampQueue(device.now, await device.db.deviceId());
        });
        expect(await device.engine.queueNotFullySynced(), isTrue);
        final during = <bool>[];
        server.onRequest = (_) async =>
            during.add(await device.engine.queueNotFullySynced());
        await device.sync();
        expect(during, [true], reason: 'not yet acknowledged while in flight');
        expect(await device.engine.queueNotFullySynced(), isFalse);
        expect(
          (server.queue('u1')!['items'] as List).map((i) => (i as Map)['guid']),
          ['g501'],
        );
      },
    );

    test('a push that fails leaves the notice', () async {
      await localQueue([for (var i = 1; i <= 501; i++) (q, 'g$i')]);
      server.seedQueue(
        'u1',
        items: [(q, 'r1')],
        updatedAt: t0 + 5000,
        deviceId: 'other',
      );
      await device.sync();
      await device.db.transaction(() async {
        await device.db.customStatement(
          "DELETE FROM queue_items WHERE guid = 'r1'",
        );
        await device.db.renumberQueue();
        await device.db.stampQueue(device.now, await device.db.deviceId());
      });
      server.failures.add(const SyncException(SyncFailureKind.network));
      await expectLater(device.engine.run(), throwsA(isA<SyncException>()));
      expect(await device.engine.queueNotFullySynced(), isTrue);
    });

    test('there is no sticky flag any more', () async {
      await localQueue([for (var i = 1; i <= 501; i++) (q, 'g$i')]);
      server.seedQueue(
        'u1',
        items: [(q, 'r1')],
        updatedAt: t0 + 5000,
        deviceId: 'other',
      );
      await device.sync();
      final keys = {
        for (final s in await device.db.select(device.db.settings).get()) s.key,
      };
      expect(keys, isNot(contains('sync_queue_tail')));
    });
  });
}
