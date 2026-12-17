import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/data/player/stream_resolver.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';

import '../data/player/just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;
import '../support/fake_network_status.dart';
import '../support/fake_playback_engine.dart';
import '../support/fake_radio.dart';
import '../support/fake_sync_server.dart';
import '../support/sync_device.dart';

class CountingStationStore extends MemoryLastStationStore {
  int writes = 0;

  @override
  Future<void> write(LastStation last) async {
    writes++;
    await super.write(last);
  }
}

void main() {
  test('real reconnect preserves the stamp; replay and switching feed write a clear', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    final audio = ControlledAudio()..dataOnLoad = true;
    final network = FakeNetworkStatus();
    final player = JustAudioEpisodePlayer(audio: audio, network: network);
    addTearDown(player.dispose);
    final app = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        lastStationStoreProvider.overrideWithValue(d.lastStation),
      ],
    );
    addTearDown(app.dispose);
    app.read(lastStationTrackerProvider);
    await app.read(lastStationProvider.future);

    final original = episode('A');
    Future<int> generation() async =>
        (await d.db.select(d.db.syncOutbox).get()).single.enqueuedAt;
    Future<void> ready(int expectedLoads) async {
      await pumpEventQueue();
      expect(audio.setUrlCompleters, hasLength(expectedLoads));
      audio.setUrlCompleters.last.complete(const Duration(hours: 1));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      await pumpEventQueue();
      expect(player.state.audioStarted, isTrue);
    }

    Future<void> reconnect(int expectedLoads) async {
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
      await ready(expectedLoads);
    }

    unawaited(player.play(podcast, original));
    await ready(1);
    expect(await d.setting('last_station'), 'null');
    final initial = await generation();
    await reconnect(2);
    expect(await generation(), initial);
    unawaited(player.play(podcast, original));
    await ready(3);
    expect(await generation(), initial + 1);
    await reconnect(4);
    expect(await generation(), initial + 1);
    final other = Podcast(
      feedUrl: Uri.parse('https://different.example/feed'),
      title: 'Different podcast with the same episode GUID',
    );
    unawaited(player.play(other, original));
    await ready(5);
    expect(player.state.podcast?.feedUrl, other.feedUrl);
    expect(await generation(), initial + 2);
    await reconnect(6);
    expect(await generation(), initial + 2);
    final next = episode('B');
    unawaited(player.play(other, next));
    await ready(7);
    expect(player.state.episode?.guid, next.guid);
    expect(await generation(), initial + 3);
    expect(await d.setting('last_station'), 'null');
  });

  test(
    'a real live dropout reopens the stream without writing a station again',
    () {
      fakeAsync((time) {
        final engine = FakePlaybackEngine('standard');
        final player = JustAudioEpisodePlayer(
          engine: engine,
          streamResolver: StreamResolver(
            createClient: () => MockClient((_) async => http.Response('', 404)),
          ),
        );
        final store = CountingStationStore();
        final app = ProviderContainer(
          overrides: [
            episodePlayerProvider.overrideWithValue(player),
            lastStationStoreProvider.overrideWithValue(store),
          ],
        );
        app.read(lastStationTrackerProvider);
        time.flushMicrotasks();
        const station = RadioStation(
          id: 's',
          name: 'S',
          streamUrl: 'https://radio.example/s',
        );
        unawaited(player.playStation(station));
        time.flushMicrotasks();
        engine.statusCtl.add(const EngineStatus(playing: true));
        time.flushMicrotasks();
        final load = player.state.loadId;
        expect((store.writes, store.value?.station), (1, station));

        engine.statusCtl.add(
          const EngineStatus(playing: false, completed: true),
        );
        time.flushMicrotasks();
        expect(player.state.waitingForNetwork, isTrue);
        time.elapse(const Duration(seconds: 1));
        expect(engine.liveLoads, hasLength(2));
        engine.statusCtl.add(const EngineStatus(playing: true));
        time.flushMicrotasks();
        expect(player.state.loadId, load);
        expect(player.state.waitingForNetwork, isFalse);
        expect((store.writes, store.value?.station), (1, station));
        app.dispose();
        unawaited(player.dispose());
        time.flushMicrotasks();
      });
    },
  );
}
