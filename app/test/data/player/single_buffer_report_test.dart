import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart';

class Audio extends ControlledAudio {
  final buffer = StreamController<Duration>.broadcast();
  @override
  Stream<Duration> get bufferedPositionStream => buffer.stream;
}

void main() {
  const length = Duration(seconds: 120);
  for (final known in [true, false]) {
    for (final seconds in [120, 108]) {
      test(
        'known=$known buffered=${seconds}s',
        () => fakeAsync((t) {
          final a = Audio();
          final p = JustAudioEpisodePlayer(audio: a);
          unawaited(p.play(podcast, episode('A')));
          t.flushMicrotasks();
          a.setUrlCompleters.single.complete(known ? length : null);
          a.stateCtl.add(PlayerState(true, ProcessingState.ready));
          t.flushMicrotasks();
          a.buffer.add(Duration(seconds: seconds));
          t.elapse(const Duration(seconds: 15));
          if (!known) a.durationCtl.add(length);
          a.positionCtl.add(const Duration(seconds: 15));
          t.elapse(const Duration(seconds: 16));
          expect(p.state.error, isNull);
          expect(p.state.playing, isTrue);
        }),
      );
    }
  }
}
