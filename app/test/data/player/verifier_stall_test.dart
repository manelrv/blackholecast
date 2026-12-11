import 'dart:async';

import 'package:blackholecast/data/player/android_effects.dart';
import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, podcast, episode;

Duration sec(int n) => Duration(seconds: n);

class GatedEffects implements AndroidEffects {
  final gate = Completer<Duration>();
  @override
  Future<Duration> skippedSilence() => gate.future;
  @override
  Future<void> setBoost(bool enabled) async {}
  @override
  Future<void> setSkipSilence(bool enabled) async {}
  @override
  Future<void> setSkipSilenceParameters(SkipSilenceParameters p) async {}
  @override
  Future<void> flushPipeline() async {}
}

void main() {
  test(
    'ignored loading seek cannot stop audible playback',
    () => fakeAsync((t) {
      final a = ControlledAudio();
      final p = JustAudioEpisodePlayer(audio: a);
      p.play(podcast, episode('A'));
      t.elapse(sec(10));
      p.seek(sec(120)); // just_audio returns without seeking while loading.
      a.setUrlCompleters.single.complete(sec(300));
      t.flushMicrotasks();
      a.stateCtl.add(PlayerState(true, ProcessingState.ready));
      for (var n = 1; n <= 21; n++) {
        a.positionCtl.add(sec(n));
        a.bufferedCtl.add(sec(n + 60)); // real audio arriving
        t.elapse(sec(1));
      }
      expect(p.state.error, isNull);
    }),
  );

  test(
    'paused position cannot satisfy the resumed deadline',
    () => fakeAsync((t) {
      final a = ControlledAudio();
      final p = JustAudioEpisodePlayer(audio: a);
      p.play(podcast, episode('A'));
      t.elapse(sec(5));
      a.setUrlCompleters.single.complete(sec(300));
      a.stateCtl.add(PlayerState(true, ProcessingState.buffering));
      t.flushMicrotasks();
      p.pause();
      a.stateCtl.add(PlayerState(false, ProcessingState.buffering));
      a.positionCtl.add(const Duration(milliseconds: 100));
      t.elapse(sec(50));
      p.resume();
      a.stateCtl.add(PlayerState(true, ProcessingState.ready));
      t.elapse(sec(29));
      expect(p.state.error, isNull);
      t.elapse(sec(1));
      expect(p.state.error, isNotNull);
    }),
  );

  test(
    'stop also abandons an Android load awaiting effects',
    () => fakeAsync((t) {
      final a = ControlledAudio();
      final effects = GatedEffects();
      final p = JustAudioEpisodePlayer(
        engine: JustAudioEngine(
          audio: a,
          android: effects,
          effects: InMemoryPlaybackEffects(),
        ),
      );
      p.play(podcast, episode('A'));
      t.elapse(sec(30));
      expect(p.state.error, isNotNull);
      effects.gate.complete(Duration.zero);
      t.flushMicrotasks();
      expect(a.setUrlCalls, isEmpty);
    }),
  );
}
