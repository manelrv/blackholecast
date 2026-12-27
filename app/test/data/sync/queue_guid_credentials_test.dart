import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// S8 of `odd/tasks/build-22.md`, queue and pull side. A queue edit that
/// touches only entries whose guid carries credentials (never sent) must not
/// restamp the queue nor push it: the server's copy would replace the one
/// another device committed meanwhile. Pulled items with such a guid (older or
/// self-hosted servers) are ignored.
const x = 'https://synthetic-user:synthetic-password@media.example/e';
final feed = Uri.parse('https://feeds.example/queue.xml');
final feedKey = feed.toString();

/// Filters X out of a pushed queue, as the server of this build does.
class FilteringServer extends FakeSyncServer {
  FilteringServer({required super.clock});

  @override
  Future<SyncResponse> sync(String accessToken, SyncRequest request) {
    final queue = request.changes?.queue;
    if (queue == null || !queue.items.any((entry) => entry.guid == x)) {
      return super.sync(accessToken, request);
    }
    final json = request.toJson();
    final changes = json['changes']! as Map<String, Object?>;
    changes['queue'] = SyncQueue(
      items: queue.items.where((entry) => entry.guid != x).toList(),
      updatedAt: queue.updatedAt,
      deviceId: queue.deviceId,
    ).toJson();
    return super.sync(accessToken, SyncRequest.fromJson(json));
  }
}

SyncDevice device(FakeSyncServer server) => SyncDevice(
  server,
  feeds: {
    feedKey: ['A', x, 'B', 'C'],
  },
);

Future<Podcast> show(SyncDevice d) async =>
    (await d.podcasts.watchSubscriptions().first).single;

Future<Episode> episode(SyncDevice d, String guid) async =>
    (await show(d)).episodes.singleWhere((e) => e.guid == guid);

Future<void> add(SyncDevice d, String guid) async =>
    d.queue.addLast(await show(d), await episode(d, guid));

Future<void> remove(SyncDevice d, String guid) async =>
    d.queue.remove(await show(d), await episode(d, guid));

Future<List<String>> local(SyncDevice d) async => [
  for (final row in await (d.db.select(
    d.db.queueItems,
  )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
    row.guid,
];

List<String> remote(FakeSyncServer server) => [
  for (final i in server.queue('u1')!['items']! as List)
    (i as Map)['guid']! as String,
];

Future<bool> queueQueued(SyncDevice d) async =>
    (await d.outbox()).contains((SyncKind.queue, ''));

void main() {
  late DateTime now;
  late FilteringServer server;
  late SyncDevice a;
  late SyncDevice b;

  setUp(() {
    now = syncEpoch;
    server = FilteringServer(clock: () => now);
    a = device(server);
    b = device(server);
  });

  void at(int seconds) =>
      now = a.now = b.now = syncEpoch.add(Duration(seconds: seconds));

  /// Device A queues [initial] and syncs (the server keeps what is not X); B
  /// pulls it, then commits [B, C]. A has not seen that edit when [body] runs.
  Future<void> staleA(
    List<String> initial,
    Future<void> Function() body,
  ) async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    for (final guid in initial) {
      await add(a, guid);
    }
    await a.sync();
    await b.sync();
    expect(await local(b), ['A', 'B']);
    at(10);
    await remove(b, 'A');
    await add(b, 'C');
    await b.sync();
    expect(remote(server), ['B', 'C']);
    at(20);
    await body();
  }

  Future<void> expectBKeepsItsQueue() async {
    expect(await queueQueued(a), isFalse);
    await a.sync();
    await b.sync();
    expect(remote(server), ['B', 'C']);
    expect(await local(b), ['B', 'C']);
  }

  group('an edit of only credentialed entries', () {
    test('add: no stamp, no push', () async {
      await staleA(['A', 'B'], () async {
        await add(a, x);
        expect(await local(a), ['A', 'B', x]);
        await expectBKeepsItsQueue();
        expect(await local(a), ['B', 'C', x]);
      });
    });

    test('move: no stamp, no push', () async {
      await staleA(['A', x, 'B'], () async {
        await a.queue.move(1, 0); // X before A
        expect(await local(a), [x, 'A', 'B']);
        await expectBKeepsItsQueue();
      });
    });

    test('remove: no stamp, no push', () async {
      await staleA(['A', x, 'B'], () async {
        await remove(a, x);
        expect(await local(a), ['A', 'B']);
        await expectBKeepsItsQueue();
      });
    });

    test('clear of a queue that holds only X: no stamp, no push', () async {
      await a.podcasts.subscribe(feed);
      await a.sync();
      await add(a, x);
      await a.sync();
      await b.sync();
      at(10);
      await add(b, 'B');
      await b.sync();
      at(20);
      await a.queue.clear();
      expect(await local(a), isEmpty);
      expect(await queueQueued(a), isFalse);
      await a.sync();
      expect(remote(server), ['B']);
    });
  });

  group('an edit that changes the shared order still stamps and pushes', () {
    test('mixed: public and private entries', () async {
      await staleA(['A', 'B'], () async {
        await remove(a, 'A');
        await add(a, x);
        expect(await queueQueued(a), isTrue);
        await a.sync();
        expect(remote(server), ['B']);
        expect(await local(a), ['B', x]);
      });
    });

    test('public only', () async {
      await staleA(['A', x, 'B'], () async {
        await remove(a, 'B');
        expect(await queueQueued(a), isTrue);
      });
    });

    test('clear of a mixed queue', () async {
      await staleA(['A', x, 'B'], () async {
        await a.queue.clear();
        expect(await queueQueued(a), isTrue);
        await a.sync();
        expect(remote(server), isEmpty);
      });
    });
  });

  test('clock clamp keeps X when the server filters the queue', () async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    a.now = syncEpoch.add(const Duration(hours: 1));
    for (final guid in ['A', x, 'B']) {
      await add(a, guid);
    }
    await a.sync();
    expect(await a.outbox(), isEmpty);
    final guids = await local(a);
    expect(guids.where((guid) => guid != x), ['A', 'B']);
    expect(guids, contains(x));
  });
}
