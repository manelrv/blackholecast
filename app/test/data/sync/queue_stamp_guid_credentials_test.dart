import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

final publicFeed = Uri.parse('https://feeds.example/public.xml');
final privateFeed = Uri.parse('https://feeds.example/private.xml');
const x = 'https://probe:synthetic@cdn.example/x';
Future<Podcast> show(SyncDevice d, Uri feed) async =>
    (await d.podcasts.watchSubscriptions().first).singleWhere(
      (p) => p.feedUrl == feed,
    );
Future<void> add(SyncDevice d, Uri feed, String guid) async {
  final p = await show(d, feed);
  await d.queue.addLast(p, p.episodes.singleWhere((e) => e.guid == guid));
}

/// S8 of `odd/tasks/build-22.md`: a device with a stale view of the shared
/// queue that edits only an entry which never leaves it (a guid with
/// credentials, from a feed of its own) must not queue or push the queue, so
/// another device's committed `[B, C]` stays. Unsubscribing from that feed is
/// such an edit; a mixed edit still pushes.
void main() {
  for (final kind in [
    'addLast',
    'playNext',
    'move',
    'remove',
    'takeFirst',
    'orphan',
    'clear private',
    'clear mixed',
    'unsubscribe private',
  ]) {
    test('stale device: $kind', () async {
      var time = syncEpoch;
      final server = FakeSyncServer(clock: () => time);
      final feeds = {
        publicFeed.toString(): ['A', 'B', 'C'],
        privateFeed.toString(): [x],
      };
      final a = SyncDevice(server, feeds: feeds);
      final b = SyncDevice(server, feeds: feeds);
      List<Object?> remote() => (server.queue('u1')!['items'] as List)
          .map((item) => (item as Map)['guid'])
          .toList();
      void at(int seconds) =>
          time = a.now = b.now = syncEpoch.add(Duration(seconds: seconds));
      await a.podcasts.subscribe(publicFeed);
      await a.podcasts.subscribe(privateFeed);
      final p = await show(a, privateFeed);
      final ep = p.episodes.single;
      if (!['addLast', 'playNext'].contains(kind)) await add(a, privateFeed, x);
      if (kind != 'clear private') {
        await add(a, publicFeed, 'A');
        await add(a, publicFeed, 'B');
      }
      await a.sync();
      await b.sync();
      at(10);
      await b.queue.clear();
      await add(b, publicFeed, 'B');
      await add(b, publicFeed, 'C');
      await b.sync();
      expect(remote(), ['B', 'C']);
      at(20);
      switch (kind) {
        case 'addLast':
          await a.queue.addLast(p, ep);
        case 'playNext':
          await a.queue.playNext(p, ep);
        case 'move':
          await a.queue.move(0, 2);
        case 'remove':
          await a.queue.remove(p, ep);
        case 'takeFirst':
          expect((await a.queue.takeFirst())!.episode.guid, x);
        case 'orphan':
          await (a.db.delete(
            a.db.episodes,
          )..where((e) => e.guid.equals(x))).go();
          await a.queue.remove(p, ep);
          expect(
            (await a.db.select(a.db.queueItems).get()).map((e) => e.guid),
            isNot(contains(x)),
          );
        case 'clear private':
        case 'clear mixed':
          await a.queue.clear();
        case 'unsubscribe private':
          await a.podcasts.unsubscribe(privateFeed);
      }
      final queued = (await a.outbox()).contains(('queue', ''));
      await a.sync();
      await b.sync();
      expect(remote(), kind == 'clear mixed' ? isEmpty : ['B', 'C']);
      expect(queued, kind == 'clear mixed');
      expect(await a.outbox(), isEmpty);
    });
  }
}
