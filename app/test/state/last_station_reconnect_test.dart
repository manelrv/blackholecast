import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../data/player/just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;
import '../support/fake_network_status.dart';
import '../support/fake_radio.dart';

class CountingStore extends MemoryLastStationStore {
  CountingStore(super.value);
  var clears = 0;
  @override
  Future<void> clear() async {
    clears++;
    await super.clear();
  }
}

void main() {
  test(
    'automatic podcast reconnect does not record another last-item clear',
    () async {
      final audio = ControlledAudio()..dataOnLoad = true;
      final network = FakeNetworkStatus();
      final player = JustAudioEpisodePlayer(audio: audio, network: network);
      addTearDown(player.dispose);
      final store = CountingStore(
        LastStation(
          const RadioStation(
            id: 's',
            name: 'S',
            streamUrl: 'https://radio.example/s',
          ),
          DateTime.utc(2026, 5, 1),
        ),
      );
      final app = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          lastStationStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(app.dispose);
      app.read(lastStationTrackerProvider);
      await app.read(lastStationProvider.future);

      const duration = Duration(hours: 1);
      unawaited(player.play(podcast, episode('A')));
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(duration);
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      await pumpEventQueue();
      expect(store.clears, 1);
      for (var i = 0; i < 3; i++) {
        expect(player.state.audioStarted, isTrue);
        network.set(NetworkType.none);
        audio.errorCtl.add(
          PlayerException(
            0,
            'Source error',
            0,
            networkFailurePosition: const Duration(seconds: 42),
          ),
        );
        await pumpEventQueue();
        expect(player.state.waitingForNetwork, isTrue);
        network.set(NetworkType.wifi);
        await pumpEventQueue();
        expect(audio.setUrlCompleters, hasLength(i + 2));
        audio.setUrlCompleters.last.complete(duration);
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        await pumpEventQueue();
      }
      expect(store.clears, 1);
    },
  );

  test(
    'user replay of the same episode after a network wait stamps a fresh clear',
    () async {
      final audio = ControlledAudio()..dataOnLoad = true;
      final network = FakeNetworkStatus();
      final player = JustAudioEpisodePlayer(audio: audio, network: network);
      addTearDown(player.dispose);
      final store = CountingStore(
        LastStation(
          const RadioStation(
            id: 's',
            name: 'S',
            streamUrl: 'https://radio.example/s',
          ),
          DateTime.utc(2026, 5, 1),
        ),
      );
      final app = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          lastStationStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(app.dispose);
      app.read(lastStationTrackerProvider);
      await app.read(lastStationProvider.future);

      unawaited(player.play(podcast, episode('A')));
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(const Duration(hours: 1));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      await pumpEventQueue();
      expect(store.clears, 1);
      network.set(NetworkType.none);
      audio.errorCtl.add(
        PlayerException(
          0,
          'Source error',
          0,
          networkFailurePosition: const Duration(seconds: 42),
        ),
      );
      await pumpEventQueue();
      expect(player.state.waitingForNetwork, isTrue);
      unawaited(player.play(podcast, episode('A')));
      await pumpEventQueue();
      expect(store.clears, 2);
    },
  );
}
