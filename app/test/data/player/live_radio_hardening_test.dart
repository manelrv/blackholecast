import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

import '../../support/fake_playback_engine.dart';

const a = RadioStation(id: 'a', name: 'A', streamUrl: 'https://radio.test/a');
const b = RadioStation(id: 'b', name: 'B', streamUrl: 'https://radio.test/b');
const retry = Duration(seconds: 1);
const ready = EngineStatus(playing: true);
const ended = EngineStatus(playing: false, completed: true);

class ReplayIcy extends FakePlaybackEngine {
  ReplayIcy() : super('icy');
  final titles = BehaviorSubject<String?>.seeded(null);
  @override
  Stream<String?> get icyTitles => titles.stream;
}

void main() {
  test(
    'ready after retry clears the reconnect state',
    () => fakeAsync((clock) {
      final e = FakePlaybackEngine('radio');
      final p = JustAudioEpisodePlayer(engine: e);
      unawaited(p.playStation(a));
      clock.flushMicrotasks();
      e.statusCtl
        ..add(ready)
        ..add(ended);
      clock.elapse(retry);
      e.statusCtl.add(ready);
      clock.flushMicrotasks();
      expect(e.liveLoads, hasLength(2));
      expect(p.state.waitingForNetwork, isFalse);
    }),
  );

  test(
    'rebuffering is not steady playback',
    () => fakeAsync((clock) {
      final e = FakePlaybackEngine('radio');
      final p = JustAudioEpisodePlayer(engine: e, liveDelays: [retry]);
      unawaited(p.playStation(a));
      clock.flushMicrotasks();
      e.statusCtl.add(ended);
      clock.elapse(retry);
      e.statusCtl.add(ready);
      clock.elapse(const Duration(seconds: 10));
      e.statusCtl.add(const EngineStatus(playing: true, loading: true));
      clock.elapse(const Duration(seconds: 21));
      e.statusCtl.add(ended);
      clock.elapse(retry);
      expect(e.liveLoads, hasLength(2));
      expect(p.state.error, isA<AudioConnectionLost>());
    }),
  );

  test('new station does not replay the old station title', () async {
    final e = ReplayIcy();
    final p = JustAudioEpisodePlayer(engine: e);
    addTearDown(() async {
      await p.dispose();
      await e.titles.close();
    });
    await p.playStation(a);
    e.titles.add('Previous station song');
    await FakePlaybackEngine.pumpMicrotasks();
    expect(p.state.liveTitle, 'Previous station song');
    await p.playStation(b);
    await FakePlaybackEngine.pumpMicrotasks();
    expect(p.state.liveTitle, isNull);
  });

  test('an ICY title loses control characters and is capped', () async {
    final e = ReplayIcy();
    final p = JustAudioEpisodePlayer(engine: e);
    addTearDown(() async {
      await p.dispose();
      await e.titles.close();
    });
    await p.playStation(a);
    e.titles.add('  Song\u0000 \u0007name\n  ');
    await FakePlaybackEngine.pumpMicrotasks();
    expect(p.state.liveTitle, 'Song name');
    e.titles.add('x' * 1000);
    await FakePlaybackEngine.pumpMicrotasks();
    expect(p.state.liveTitle, hasLength(liveTitleMaxLength));
    e.titles.add('\u0000\u0007');
    await FakePlaybackEngine.pumpMicrotasks();
    expect(p.state.liveTitle, isNull);
  });

  test(
    'a fresh title of the next station equal to the last one is shown',
    () async {
      final e = FakePlaybackEngine('icy');
      final p = JustAudioEpisodePlayer(engine: e);
      addTearDown(p.dispose);
      await p.playStation(a);
      e.icyCtl.add('News');
      await FakePlaybackEngine.pumpMicrotasks();
      await p.playStation(b);
      e.icyCtl.add('News');
      await FakePlaybackEngine.pumpMicrotasks();
      expect(p.state.liveTitle, 'News');
    },
  );

  test(
    'station B rejects station A title replayed after B reconnects',
    () => fakeAsync((clock) {
      final e = ReplayIcy();
      final p = JustAudioEpisodePlayer(engine: e);
      unawaited(p.playStation(a));
      clock.flushMicrotasks();
      e.titles.add('Station A only');
      clock.flushMicrotasks();
      unawaited(p.playStation(b));
      clock.flushMicrotasks();
      e.statusCtl.add(ended);
      clock.elapse(const Duration(seconds: 1));
      expect(e.liveLoads.map((load) => load.$1), [
        a.streamUrl,
        b.streamUrl,
        b.streamUrl,
      ]);
      expect(p.state.liveTitle, isNull);
    }),
  );
}
