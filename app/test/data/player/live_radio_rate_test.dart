import 'dart:async';

import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_playback_engine.dart';

const station = RadioStation(
  id: 'a',
  name: 'A',
  streamUrl: 'https://radio.test/a',
);

/// Hardening of live radio (T3, S4.6): reconnect budget, ICY titles, system
/// rate commands and playlist reading.
void main() {
  test('awaiting dispose invalidates a blocked radio reconnect', () async {
    final e = FakePlaybackEngine('radio');
    final p = JustAudioEpisodePlayer(engine: e, liveDelays: [Duration.zero]);
    await p.playStation(station);
    final loading = Completer<void>();
    final gate = Completer<void>();
    e.loadGate = gate.future;
    e.onLoad = loading.complete;
    e.statusCtl.add(const EngineStatus(playing: false, completed: true));
    await loading.future;
    await p.dispose();
    gate.complete();
    await FakePlaybackEngine.pumpMicrotasks();
    expect(e.liveLoads, hasLength(2));
    expect(e.playCalls, 1);
    expect(e.disposed, isTrue);
  });

  test(
    'a system rate command on radio does not change the next podcast speed',
    () async {
      final e = FakePlaybackEngine('radio');
      final p = JustAudioEpisodePlayer(engine: e);
      final handler = EpisodeAudioHandler(p, flush: () async {});
      addTearDown(() async {
        await handler.dispose();
        await p.dispose();
      });
      await p.playStation(station);
      await handler.setSpeed(1.5);
      expect(p.state.speed, 1);
      await p.play(
        Podcast(feedUrl: Uri.parse('https://feed.test/p'), title: 'P'),
        Episode(
          guid: 'ep',
          title: 'E',
          enclosure: Enclosure(url: Uri.parse('https://feed.test/e.mp3')),
        ),
      );
      expect(p.state.speed, 1);
    },
  );
}
