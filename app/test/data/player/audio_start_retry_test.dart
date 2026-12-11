import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

/// I28: whatever happens after an [AudioStartTimeout], playing again loads
/// the episode again with a fresh 30 s deadline.
void main() {
  final epA = episode('A');
  const thirty = Duration(seconds: 30);

  (ControlledAudio, JustAudioEpisodePlayer) build(FakeAsync async) {
    final audio = ControlledAudio();
    final player = JustAudioEpisodePlayer(audio: audio);
    async.flushMicrotasks();
    return (audio, player);
  }

  /// Plays [epA] and lets the first attempt time out.
  (ControlledAudio, JustAudioEpisodePlayer) timedOut(FakeAsync async) {
    final (audio, player) = build(async);
    unawaited(player.play(podcast, epA));
    async.elapse(thirty);
    expect(player.state.error, isA<AudioStartTimeout>());
    return (audio, player);
  }

  /// The hung iOS engine after the stop: a phantom position running on, a
  /// jump back, buffered stuck at the start position.
  void phantomEvents(FakeAsync async, ControlledAudio audio) {
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.bufferedCtl.add(const Duration(seconds: 25));
    for (final s in [26, 27, 43, 25, 26]) {
      audio.positionCtl.add(Duration(seconds: s));
      audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      async.elapse(const Duration(seconds: 1));
    }
  }

  void expectTimesOutAgain(FakeAsync async, JustAudioEpisodePlayer player) {
    expect(player.state.error, isNull);
    async.elapse(const Duration(seconds: 29));
    expect(player.state.error, isNull);
    async.elapse(const Duration(seconds: 1));
    expect(player.state.error, isA<AudioStartTimeout>());
  }

  test('retry with the error still set times out again at 30 s', () {
    fakeAsync((async) {
      final (audio, player) = timedOut(async);
      unawaited(player.resume());
      async.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      expectTimesOutAgain(async, player);
      expect(audio.stopCalls, 2);
    });
  });

  test('engine events after the stop never turn the retry into a silent '
      'loop', () {
    fakeAsync((async) {
      final (audio, player) = timedOut(async);
      phantomEvents(async, audio);
      unawaited(player.resume());
      async.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      expect(audio.playCalls, 0);
      expectTimesOutAgain(async, player);
      expect(audio.playCalls, 0);
    });
  });

  test('play of the same episode after the timeout times out again', () {
    fakeAsync((async) {
      final (audio, player) = timedOut(async);
      unawaited(player.play(podcast, epA));
      async.flushMicrotasks();
      expect(audio.setUrlCalls, hasLength(2));
      expectTimesOutAgain(async, player);
    });
  });

  test('data arriving at 10 s of the retry plays without an error', () {
    fakeAsync((async) {
      final (audio, player) = timedOut(async);
      unawaited(player.resume());
      async.elapse(const Duration(seconds: 10));
      audio.setUrlCompleters.last.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.positionCtl.add(const Duration(seconds: 1));
      audio.bufferedCtl.add(const Duration(minutes: 5));
      async.elapse(const Duration(minutes: 2));
      expect(player.state.error, isNull);
      expect(player.state.playing, isTrue);
      expect(audio.playCalls, 1);
    });
  });

  test('a phantom position that jumps back below a stale buffered value is '
      'not an audio start', () {
    fakeAsync((async) {
      final (audio, player) = timedOut(async);
      unawaited(player.resume());
      async.flushMicrotasks();
      audio.setUrlCompleters.last.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      // Buffered keeps up with the running position (no data ahead of it),
      // then the position jumps back: the old buffered value is now "ahead".
      for (final s in [26, 30, 43]) {
        audio.positionCtl.add(Duration(seconds: s));
        audio.bufferedCtl.add(Duration(seconds: s));
        async.elapse(const Duration(seconds: 1));
      }
      audio.positionCtl.add(const Duration(seconds: 25));
      async.elapse(const Duration(seconds: 1));
      async.elapse(const Duration(seconds: 25));
      expect(player.state.error, isNull);
      async.elapse(const Duration(seconds: 1));
      expect(player.state.error, isA<AudioStartTimeout>());
    });
  });

  test(
    'a stale buffered report ahead of the playhead is not an audio start',
    () {
      fakeAsync((async) {
        final (audio, player) = timedOut(async);
        unawaited(player.resume());
        async.flushMicrotasks();
        audio.setUrlCompleters.last.complete(const Duration(minutes: 5));
        async.flushMicrotasks();
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        audio.positionCtl.add(const Duration(seconds: 25));
        // The first report of the retry is a leftover far past the playhead;
        // it never grows because no byte arrives.
        audio.bufferedCtl.add(const Duration(seconds: 43));
        for (final s in [26, 27, 28, 25, 26]) {
          audio.positionCtl.add(Duration(seconds: s));
          audio.bufferedCtl.add(const Duration(seconds: 43));
          async.elapse(const Duration(seconds: 1));
        }
        async.elapse(const Duration(seconds: 24));
        expect(player.state.error, isNull);
        async.elapse(const Duration(seconds: 1));
        expect(player.state.error, isA<AudioStartTimeout>());
      });
    },
  );

  test('buffered reported at the start position, then growing, is the audio '
      'arriving', () {
    fakeAsync((async) {
      final (audio, player) = timedOut(async);
      unawaited(player.resume());
      async.flushMicrotasks();
      audio.setUrlCompleters.last.complete(const Duration(minutes: 5));
      async.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.positionCtl.add(const Duration(milliseconds: 25410));
      audio.bufferedCtl.add(const Duration(milliseconds: 25410));
      async.elapse(const Duration(seconds: 3));
      audio.bufferedCtl.add(const Duration(seconds: 37));
      async.elapse(const Duration(minutes: 1));
      expect(player.state.error, isNull);
    });
  });
}
