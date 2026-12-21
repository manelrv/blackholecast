import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// S4 and S7 of `odd/tasks/i42-local-audio.md`: the Up Next queue syncs as one
/// list, so the entries of My files are stripped from what is sent and a
/// remote queue never drops them (they stay after the episode they followed).
void main() {
  late FakeSyncServer server;
  late SyncDevice d;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final t0 = ms(syncEpoch);
  const local = localFilesFeedUrlText;

  setUp(() async {
    server = FakeSyncServer(clock: () => d.now);
    d = SyncDevice(server);
    // Bound to the account already: no snapshot in these tests.
    await d.sync();
    server.requests.clear();
  });

  /// Replaces the queue rows with [order] without stamping (what a local
  /// change leaves; the stamp is made by the first real change).
  Future<void> setQueue(List<(String, String)> order) async {
    await d.db.delete(d.db.queueItems).go();
    for (final (i, (f, g)) in order.indexed) {
      await d.db
          .into(d.db.queueItems)
          .insert(
            QueueItemsCompanion.insert(
              feedUrl: f,
              guid: g,
              position: i,
              addedAt: d.now,
            ),
          );
    }
  }

  Future<List<(String, String)>> queueRows() async => [
    for (final r in await (d.db.select(
      d.db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
      (r.feedUrl, r.guid),
  ];

  Future<void> subscribe() async {
    await d.podcasts.subscribe(feed);
    final p = (await d.podcasts.watchSubscriptions().first).single;
    await d.queue.addLast(p, p.episodes[0]);
  }

  List<(String, String)> sentItems() {
    final items = server.queue('u1')!['items']! as List;
    return [
      for (final i in items.cast<Map<String, Object?>>())
        (i['feed_url']! as String, i['guid']! as String),
    ];
  }

  group('outgoing queue', () {
    test('local entries are left out and the episodes keep their order; '
        'nothing local reaches the server', () async {
      await subscribe();
      await setQueue([(feedKey, 'g1'), (local, 'L1'), (feedKey, 'g2')]);

      await d.sync();

      expect(sentItems(), [(feedKey, 'g1'), (feedKey, 'g2')]);
      for (final request in server.requests) {
        expect(jsonEncode(request), isNot(contains('blackholecast-local')));
      }
      // Still here, in place, after the round trip.
      expect(await queueRows(), [
        (feedKey, 'g1'),
        (local, 'L1'),
        (feedKey, 'g2'),
      ]);
    });

    test('a queue of local entries only is not "part of the queue stays '
        'here"', () async {
      await subscribe();
      await setQueue([(feedKey, 'g1'), (local, 'L1')]);
      await d.sync();
      expect(await d.engine.queueNotFullySynced(), isFalse);
    });
  });

  group('a remote queue is applied', () {
    Future<void> receive(List<String> guids) async {
      server.seedQueue(
        'u1',
        items: [for (final g in guids) (feedKey, g)],
        updatedAt: t0 + 5000,
        deviceId: 'dev-x',
      );
      await d.sync();
    }

    test('local entries stay after the episode they followed', () async {
      await subscribe();
      await setQueue([
        (feedKey, 'g1'),
        (local, 'L1'),
        (local, 'L2'),
        (feedKey, 'g2'),
      ]);
      await receive(['g2', 'g1', 'g3']);
      expect(await queueRows(), [
        (feedKey, 'g2'),
        (feedKey, 'g1'),
        (local, 'L1'),
        (local, 'L2'),
        (feedKey, 'g3'),
      ]);
    });

    test('an entry that led the queue still leads it', () async {
      await subscribe();
      await setQueue([(local, 'L1'), (feedKey, 'g1')]);
      await receive(['g2']);
      expect(await queueRows(), [(local, 'L1'), (feedKey, 'g2')]);
    });

    test('when the episode they followed is gone they keep their relative '
        'position, never dropped', () async {
      await subscribe();
      await setQueue([(feedKey, 'g1'), (local, 'L1'), (feedKey, 'g2')]);
      await receive(['g2', 'g3']);
      expect(await queueRows(), [
        (feedKey, 'g2'),
        (local, 'L1'),
        (feedKey, 'g3'),
      ]);
    });

    test('an empty remote queue still keeps them', () async {
      await subscribe();
      await setQueue([(feedKey, 'g1'), (local, 'L1')]);
      await receive([]);
      expect(await queueRows(), [(local, 'L1')]);
    });

    test('applying it stamps and queues nothing', () async {
      await subscribe();
      await setQueue([(feedKey, 'g1'), (local, 'L1')]);
      await d.sync();
      await receive(['g2', 'g1']);
      expect(await d.outbox(), isEmpty);
    });
  });

  test('a normal queue still replaces the rows and syncs both ways', () async {
    await subscribe();
    await d.sync();
    expect(sentItems(), [(feedKey, 'g1')]);
    server.seedQueue(
      'u1',
      items: [(feedKey, 'g2'), (feedKey, 'g1')],
      updatedAt: t0 + 5000,
      deviceId: 'dev-x',
    );
    await d.sync();
    expect(await queueRows(), [(feedKey, 'g2'), (feedKey, 'g1')]);
  });
}
