import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, podcast, episode;

Duration sec(int n) => Duration(seconds: n);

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
}
