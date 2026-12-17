import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_sync_server.dart';
import '../support/sync_device.dart';

void main() {
  test(
    'episode loads write one fresh clear; ticks and reconnects write none',
    () async {
      final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
      final player = FakeEpisodePlayer();
      addTearDown(player.dispose);
      final c = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          lastStationStoreProvider.overrideWithValue(d.lastStation),
        ],
      );
      addTearDown(c.dispose);
      c.read(lastStationTrackerProvider);
      await c.read(lastStationProvider.future);

      final feed = Podcast(
        feedUrl: Uri.parse('https://podcast.example/f'),
        title: 'P',
      );
      final episode = Episode(
        guid: 'e1',
        title: 'E',
        enclosure: Enclosure(url: Uri.parse('https://podcast.example/e1.mp3')),
      );
      const station = RadioStation(
        id: 's',
        name: 'S',
        streamUrl: 'https://radio.example/s',
      );
      Future<int> generation() async =>
          (await d.db.select(d.db.syncOutbox).get()).single.enqueuedAt;
      await player.playStation(station);
      await pumpEventQueue();
      final initial = await generation();
      for (var i = 0; i < 50; i++) {
        player.emit(
          player.state.copyWith(waitingForNetwork: true, loading: true),
        );
        player.emit(
          player.state.copyWith(waitingForNetwork: false, loading: false),
        );
      }
      await pumpEventQueue();
      expect(await generation(), initial);
      await player.play(feed, episode);
      await pumpEventQueue();
      expect(await d.setting('last_station'), 'null');
      expect(await generation(), initial + 1);
      for (var i = 0; i < 50; i++) {
        player.emit(
          player.state.copyWith(
            position: Duration(seconds: i),
            waitingForNetwork: true,
          ),
        );
        player.emit(player.state.copyWith(waitingForNetwork: false));
      }
      await pumpEventQueue();
      expect(await generation(), initial + 1);
      await player.play(feed, episode);
      await pumpEventQueue();
      expect(await generation(), initial + 2);
    },
  );
}
