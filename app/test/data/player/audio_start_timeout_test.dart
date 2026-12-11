import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_local_episode_files.dart';
import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

/// Rule A of I28: a streamed episode that makes no audio within
/// [audioStartTimeout] of the play request stops with [AudioStartTimeout].
void main() {
  final epA = episode('A');

  /// A player over a fresh [ControlledAudio], inside [async].
  (ControlledAudio, JustAudioEpisodePlayer) build(
    FakeAsync async, {
    FakeLocalEpisodeFiles? files,
  }) {
    final audio = ControlledAudio();
    final player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
    async.flushMicrotasks();
    return (audio, player);
  }

  /// Engine ready and playing at [at], with data buffered well ahead of it:
  /// the audio is arriving.
  void startAudio(ControlledAudio audio, Duration at) {
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.positionCtl.add(at);
    audio.bufferedCtl.add(at + const Duration(minutes: 5));
  }

  test('the timeout is 30 seconds', () {
    expect(audioStartTimeout, const Duration(seconds: 30));
  });

  test('A1: a stream still loading at 30 s stops with the message', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 29));
      expect(player.state.error, isNull);
      expect(player.state.loading, isTrue);

      async.elapse(const Duration(seconds: 1));
      expect(player.state.error, isA<AudioStartTimeout>());
      expect(player.state.loading, isFalse);
      expect(player.state.playing, isFalse);
      expect(audio.stopCalls, 1);
    });
  });

  test('A1: playing again after the message loads the episode again', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(audioStartTimeout);
      expect(player.state.error, isA<AudioStartTimeout>());

      unawaited(player.resume());
      async.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      expect(player.state.error, isNull);
      expect(player.state.loading, isTrue);
    });
  });

  test('A1: a late answer of the abandoned load never starts audio', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(audioStartTimeout);
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      expect(audio.playCalls, 0);
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('A2: audio that starts at 10 s never shows the message', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 10));
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      startAudio(audio, const Duration(seconds: 1));
      async.elapse(const Duration(minutes: 2));
      expect(player.state.error, isNull);
      expect(player.state.playing, isTrue);
    });
  });

  test('A3: a downloaded local file never triggers it', () {
    fakeAsync((async) {
      final files = FakeLocalEpisodeFiles({
        (podcast.feedUrl, 'A'): '/private/dl/a.mp3',
      });
      final (audio, player) = build(async, files: files);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(minutes: 2));
      expect(audio.setFilePathCalls, ['/private/dl/a.mp3']);
      expect(player.state.error, isNull);
      expect(player.state.loading, isTrue);
    });
  });

  test('A4: buffering in mid-episode after audio started never triggers', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      startAudio(audio, const Duration(seconds: 5));
      async.elapse(const Duration(seconds: 20));
      audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
      async.elapse(const Duration(minutes: 3));
      expect(player.state.error, isNull);
      expect(player.state.loading, isTrue);
    });
  });

  test('a stream the user paused while loading never shows the message', () {
    fakeAsync((async) {
      final (_, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 5));
      unawaited(player.pause());
      async.elapse(const Duration(minutes: 1));
      expect(player.state.error, isNull);
    });
  });

  test('a newer play request restarts the 30 s count', () {
    fakeAsync((async) {
      final (_, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 20));
      unawaited(player.play(podcast, episode('B')));
      async.elapse(const Duration(seconds: 20));
      expect(player.state.error, isNull);
      async.elapse(const Duration(seconds: 10));
      expect(player.state.error, isA<AudioStartTimeout>());
      expect(player.state.episode?.guid, 'B');
    });
  });

  test('existing: a stream that loads and plays behaves as before', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      expect(audio.playCalls, 1);
      expect(player.state.error, isNull);
      startAudio(audio, const Duration(seconds: 1));
      async.elapse(const Duration(minutes: 1));
      expect(player.state.error, isNull);
    });
  });

  test('D1: rewinding to 0 within 30 s of the audible start keeps playing', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      startAudio(audio, const Duration(seconds: 3));
      async.elapse(const Duration(seconds: 5));
      unawaited(player.seek(Duration.zero));
      audio.positionCtl.add(Duration.zero);
      async.elapse(const Duration(minutes: 2));
      expect(player.state.error, isNull);
      expect(audio.stopCalls, 0);
    });
  });

  test('D2: a forward seek during a hung load still times out at 30 s', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 10));
      unawaited(player.seek(const Duration(minutes: 2)));
      audio.positionCtl.add(const Duration(minutes: 2));
      async.elapse(const Duration(seconds: 19));
      expect(player.state.error, isNull);
      async.elapse(const Duration(seconds: 1));
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('D3: pause at 10 s and resume at 40 s times out at 70 s', () {
    fakeAsync((async) {
      final (_, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 10));
      unawaited(player.pause());
      async.elapse(const Duration(seconds: 30));
      expect(player.state.error, isNull);
      unawaited(player.resume());
      async.elapse(const Duration(seconds: 29));
      expect(player.state.error, isNull);
      async.elapse(const Duration(seconds: 1));
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('D4: the timeout aborts the pending load and a retry plays', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(audioStartTimeout);
      expect(audio.stopCalls, 1);
      expect(player.state.error, isA<AudioStartTimeout>());

      unawaited(player.resume());
      async.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      audio.setUrlCompleters.last.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      startAudio(audio, const Duration(seconds: 1));
      async.elapse(const Duration(minutes: 2));
      expect(player.state.error, isNull);
      expect(audio.playCalls, 1);
      expect(player.state.playing, isTrue);
    });
  });

  test('iOS hang: ready, playing and a 16 us position with nothing buffered '
      'still times out', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.positionCtl.add(const Duration(microseconds: 16));
      audio.bufferedCtl.add(Duration.zero);
      async.elapse(const Duration(seconds: 29));
      expect(player.state.error, isNull);
      async.elapse(const Duration(seconds: 1));
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('iOS hang: a position running on with nothing buffered still times '
      'out', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      for (var n = 1; n <= 30; n++) {
        audio.positionCtl.add(Duration(seconds: n));
        audio.bufferedCtl.add(Duration.zero);
        async.elapse(const Duration(seconds: 1));
      }
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('data buffered less than a second ahead is not an audio start', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      audio.positionCtl.add(const Duration(seconds: 2));
      audio.bufferedCtl.add(const Duration(seconds: 3));
      async.elapse(audioStartTimeout);
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('data arriving while paused counts as the start', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 5));
      unawaited(player.pause());
      // Real data grows report after report (a single report that never
      // grows is what iOS sends with no byte arrived).
      audio.bufferedCtl.add(const Duration(seconds: 12));
      audio.bufferedCtl.add(const Duration(minutes: 1));
      unawaited(player.resume());
      async.elapse(const Duration(minutes: 2));
      expect(player.state.error, isNull);
    });
  });

  test('URL ready but the position never moves still times out', () {
    fakeAsync((async) {
      final (audio, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 5));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      async.elapse(audioStartTimeout);
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test('switching from a hung X to Y gives Y no error from X', () {
    fakeAsync((async) {
      final (_, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 25));
      unawaited(player.play(podcast, episode('Y')));
      async.elapse(const Duration(seconds: 25));
      expect(player.state.error, isNull);
    });
  });

  test('disposing with the deadline pending throws nothing', () {
    fakeAsync((async) {
      final (_, player) = build(async);
      unawaited(player.play(podcast, epA));
      async.elapse(const Duration(seconds: 5));
      unawaited(player.dispose());
      async.elapse(const Duration(minutes: 1));
    });
  });
}
