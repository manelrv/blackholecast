import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// Unsubscribing stamps and pushes the queue only when it removes an entry
/// the server is given; removing only entries that stay on the device (a
/// guid with credentials) must not overwrite another device's newer queue.
void main() {
  for (final (label, removedGuids, pushesQueue) in [
    ('private only', ['https://u:p@audio.example/x'], false),
    ('shareable only', ['A'], true),
    ('mixed', ['https://u:p@audio.example/x', 'A'], true),
  ]) {
    test(
      'unsubscribe $label: tombstone, queue stamp and remote list',
      () async {
        final removed = Uri.parse('https://feed.example/removed');
        final kept = Uri.parse('https://feed.example/kept');
        var time = syncEpoch;
        final server = FakeSyncServer(clock: () => time);
        final feeds = {
          removed.toString(): removedGuids,
          kept.toString(): ['A', 'B', 'C'],
        };
        final a = SyncDevice(server, feeds: feeds);
        final b = SyncDevice(server, feeds: feeds);
        Future<void> queue(SyncDevice device, Uri feed, String guid) async {
          final podcast = (await device.podcasts.watchSubscriptions().first)
              .singleWhere((podcast) => podcast.feedUrl == feed);
          await device.queue.addLast(
            podcast,
            podcast.episodes.singleWhere((episode) => episode.guid == guid),
          );
        }

        List<Object?> remote() => (server.queue('u1')!['items'] as List)
            .map((item) => (item as Map)['guid'])
            .toList();
        void advance() =>
            time = a.now = b.now = time.add(const Duration(seconds: 15));

        await a.podcasts.subscribe(removed);
        await a.podcasts.subscribe(kept);
        if (!pushesQueue) await queue(a, kept, 'A');
        for (final guid in removedGuids) {
          await queue(a, removed, guid);
        }
        await queue(a, kept, 'B');
        await a.sync();
        await b.sync();
        advance();
        await b.queue.clear();
        await queue(b, kept, 'B');
        await queue(b, kept, 'C');
        await b.sync();
        expect(remote(), ['B', 'C']);
        final sharedBefore = server.queue('u1');
        final localStampBefore = await a.db.select(a.db.queueMeta).getSingle();

        advance();
        await a.podcasts.unsubscribe(removed);
        final pending = await a.outbox();
        final localStampAfter = await a.db.select(a.db.queueMeta).getSingle();
        final localRows = await a.db.select(a.db.queueItems).get();
        await a.sync();
        await b.sync();

        expect(remote(), pushesQueue ? ['B'] : ['B', 'C']);
        expect(
          server.subscription('u1', removed.toString())!['removed'],
          isTrue,
        );
        expect(pending, {
          ('subscription', removed.toString()),
          if (pushesQueue) ('queue', ''),
        });
        expect(
          localRows.map((row) => row.feedUrl),
          everyElement(kept.toString()),
        );
        if (pushesQueue) {
          expect(
            localStampAfter.updatedAt.isAfter(localStampBefore.updatedAt),
            isTrue,
          );
        } else {
          expect(localStampAfter, localStampBefore);
          expect(server.queue('u1'), sharedBefore);
        }
      },
    );
  }
}
