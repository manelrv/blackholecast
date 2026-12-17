import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

SyncEngine engineFor(SyncDevice d, FakeSyncServer server) => SyncEngine(
  db: d.db,
  transport: server,
  credentials: () async =>
      (accessToken: FakeSyncServer.tokenFor('u1'), userId: 'u1', generation: 1),
  commit: <T>(int generation, Future<T> Function() body) => body(),
  clock: () => syncEpoch,
  maxItemsPerRequest: 1,
);

void main() {
  test(
    'observed sort rollback defers both order types and drains legacy edits',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch);
      final d = SyncDevice(server);
      final engine = engineFor(d, server);
      final feed = Uri.parse('https://podcast.example/feed');
      await d.settings.setDefaultEpisodeSort(EpisodeSort.oldest);
      await d.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
      final sorts = await d.outbox();
      expect(sorts, hasLength(2));
      server.onRequest = (_) async {
        final count = server.requests.length;
        expect(count, lessThanOrEqualTo(5));
        if (count == 1) {
          for (final guid in ['e1', 'e2']) {
            await d.states.savePosition(feed, guid, const Duration(seconds: 9));
          }
        }
        if (count == 2) server.supportsEpisodeSort = false;
      };
      await engine.run();
      expect(server.requests, hasLength(3));
      expect(server.unsupportedSortsReceived, 0);
      expect(server.episodeState('u1', '$feed', 'e1')?['position_ms'], 9000);
      expect(server.episodeState('u1', '$feed', 'e2')?['position_ms'], 9000);
      expect(await d.outbox(), sorts);
      server.supportsEpisodeSort = true;
      server.onRequest = null;
      await engine.run();
      expect(await d.outbox(), isEmpty);
      expect(
        server.setting('u1', SyncedSettings.defaultEpisodeSort)?['value'],
        'oldest',
      );
      expect(server.episodeSort('u1', '$feed')?['sort'], 'longest');
    },
  );
}
