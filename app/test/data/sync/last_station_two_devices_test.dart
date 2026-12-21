import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

const station = RadioStation(
  id: 'kexp',
  name: 'KEXP',
  streamUrl: 'https://radio.example/live',
);

void main() {
  test(
    'two running devices show synced radio then synced podcast progress',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch);
      final a = SyncDevice(server);
      final b = SyncDevice(server);
      ProviderContainer app(SyncDevice d, FakeEpisodePlayer p) {
        final c = ProviderContainer(
          overrides: [
            episodePlayerProvider.overrideWithValue(p),
            episodeStateRepositoryProvider.overrideWithValue(d.states),
            podcastRepositoryProvider.overrideWithValue(d.podcasts),
            lastStationStoreProvider.overrideWithValue(d.lastStation),
            localFileLibraryProvider.overrideWithValue(FakeLocalFileLibrary()),
          ],
        );
        addTearDown(c.dispose);
        c.read(lastStationTrackerProvider);
        return c;
      }

      final playerA = FakeEpisodePlayer();
      final playerB = FakeEpisodePlayer();
      final appA = app(a, playerA), appB = app(b, playerB);
      final listener = appA.listen(continueListeningProvider, (_, _) {});
      addTearDown(listener.close);
      await appA.read(lastStationProvider.future);
      await appB.read(lastStationProvider.future);
      final podcast = await b.podcasts.subscribe(
        Uri.parse('https://podcast.example/feed'),
      );
      final episode = podcast.episodes.first;
      await playerA.playStation(station);
      await pumpEventQueue();
      await a.sync();
      await b.sync();
      await pumpEventQueue();
      expect(appB.read(resumeStationProvider), station);
      expect(playerB.stationCalls, isEmpty);
      playerA.emit(PlaybackState.idle);
      b.now = syncEpoch.add(const Duration(seconds: 1));
      await playerB.play(podcast, episode);
      const position = Duration(seconds: 42);
      await b.states.savePosition(podcast.feedUrl, episode.guid, position);
      await pumpEventQueue();
      await b.sync();
      await a.sync();
      await pumpEventQueue();
      expect(appA.read(resumeStationProvider), isNull);
      expect(appA.read(continueListeningProvider).map((i) => i.episode.guid), [
        episode.guid,
      ]);
      expect(appA.read(continueListeningProvider).first.position, position);
      expect(playerA.playCalls, isEmpty);
    },
  );

  test(
    'old server initial replay then upgrade, invalid sibling and pending clear',
    () async {
      final server = FakeSyncServer(clock: () => syncEpoch)
        ..supportsLastStation = false;
      final d = SyncDevice(server);
      await d.lastStation.write(LastStation(station, d.now));
      await d.settings.setSkipBack(30);
      await d.radio.add(
        const FavouriteStation(
          id: 'fav',
          name: 'Fav',
          streamUrl: 'https://radio.example/f',
        ),
      );
      await d.sync();
      expect(server.unsupportedLastStationReceived, 0);
      expect(server.requests.first['cursor'], isNull);
      expect(server.setting('u1', 'skip_back_seconds')?['value'], 30);
      expect(server.radioFavourite('u1', 'fav'), isNotNull);
      expect(await d.outbox(), {('setting', 'last_station')});
      server.supportsLastStation = true;
      await d.sync();
      expect(server.setting('u1', 'last_station')?['value'], isNotNull);
      expect(await d.outbox(), isEmpty);
      server.seedSetting(
        'u1',
        key: 'last_station',
        value: ['wrong-type'],
        updatedAt: ms(syncEpoch) + 10,
      );
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 45,
        updatedAt: ms(syncEpoch) + 10,
      );
      await d.sync();
      expect((await d.lastStation.read())?.station, station);
      expect(await d.setting('skip_back_seconds'), '45');
      d.now = syncEpoch.add(const Duration(seconds: 1));
      await d.lastStation.clear();
      // NOTE (parent): the original probe also asserted that a second clear()
      // leaves the outbox unchanged (clear-once). The T12 blocker 3 fix stamps
      // a fresh null on every episode load, so that assertion is intentionally
      // dropped; the rest of the probe stays.
      server.supportsLastStation = false;
      await d.sync();
      expect(server.unsupportedLastStationReceived, 0);
      expect(await d.outbox(), {('setting', 'last_station')});
      server.supportsLastStation = true;
      await d.sync();
      expect(server.setting('u1', 'last_station')?['value'], isNull);
      expect(await d.outbox(), isEmpty);
    },
  );
}
