import 'dart:async';

import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/listening_history_recorder.dart';
import 'package:blackholecast/domain/listening_stats_accumulator.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_history_repository.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

/// I29: a position the engine reports before the audio really started (I28)
/// is no progress: it is not saved, counted or recorded.
void main() {
  final epA = episode('A');
  const sec = Duration(seconds: 1);
  Duration s(int n) => Duration(seconds: n);

  late ControlledAudio audio;
  late JustAudioEpisodePlayer player;
  late FakeEpisodeStateRepository states;
  late FakeListeningStatsRepository stats;
  late FakeHistoryRepository history;
  late ListeningProgressTracker tracker;
  late ListeningStatsAccumulator accumulator;
  late ListeningHistoryRecorder recorder;

  /// Runs [body] with the real player wired to the three observers.
  void scenario(
    void Function(FakeAsync async) body, {
    FakeLocalEpisodeFiles? files,
    PodcastPlaybackSettings? settings,
  }) {
    fakeAsync((async) {
      audio = ControlledAudio();
      player = JustAudioEpisodePlayer(
        audio: audio,
        localFiles: files,
        podcastSettings: settings == null
            ? null
            : (FakePodcastPlaybackSettingsRepository()
                ..seed(podcast.feedUrl, settings)),
      );
      states = FakeEpisodeStateRepository();
      stats = FakeListeningStatsRepository();
      history = FakeHistoryRepository();
      tracker = ListeningProgressTracker(player, states);
      accumulator = ListeningStatsAccumulator(
        player,
        stats,
        now: () => async.getClock(DateTime(2026, 5, 1)).now(),
      );
      recorder = ListeningHistoryRecorder(player, history);
      async.flushMicrotasks();
      body(async);
      unawaited(tracker.dispose());
      unawaited(accumulator.dispose());
      unawaited(recorder.dispose());
      async.flushMicrotasks();
    });
  }

  /// The load of [epA] from [at], answered by the server.
  void load(FakeAsync async, Duration at) {
    unawaited(player.startAt(podcast, epA, at));
    async.flushMicrotasks();
    audio.setUrlCompleters.last.complete(const Duration(minutes: 30));
    async.flushMicrotasks();
  }

  /// iOS before any byte arrives: ready and playing, buffered at the start,
  /// a position that runs on by itself, one second at a time.
  void phantom(FakeAsync async, Duration from, int seconds) {
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.bufferedCtl.add(from);
    for (var i = 1; i <= seconds; i++) {
      audio.positionCtl.add(from + s(i));
      async.elapse(sec);
    }
  }

  /// Plays on from [from] with data buffered far ahead.
  void play(FakeAsync async, Duration from, int seconds) {
    audio.bufferedCtl.add(from + const Duration(minutes: 5));
    for (var i = 1; i <= seconds; i++) {
      audio.positionCtl.add(from + s(i));
      async.elapse(sec);
    }
  }

  int listened() => stats.totals.values.fold(0, (sum, v) => sum + v[0]);

  test('a phantom position 25 s -> 67 s (no data for 20 s) saves, counts and '
      'records nothing', () {
    scenario((async) {
      load(async, s(25));
      phantom(async, s(25), 25); // 26 s .. 50 s, buffered stuck at 25 s
      audio.positionCtl.add(s(67));
      async.elapse(sec);
      expect(player.state.audioStarted, isFalse);
      expect(player.state.position, s(67));
      unawaited(tracker.flush());
      async.flushMicrotasks();
      expect(states.savePositionCalls, isEmpty);
      expect(states.markPlayedCalls, isEmpty);
      expect(history.recorded, isEmpty);
    });
    expect(listened(), 0);
  });

  test('once real data arrives saving and counting resume from then', () {
    scenario((async) {
      load(async, s(25));
      phantom(async, s(25), 20);
      audio.positionCtl.add(s(25));
      play(async, s(25), 40);
      expect(player.state.audioStarted, isTrue);
      expect(states.savePositionCalls, isNotEmpty);
      expect(states.savePositionCalls.last.$3, s(65));
      expect(history.recorded, hasLength(1));
    });
    // The phantom 20 s are not counted: only what played after the start.
    expect(listened(), lessThanOrEqualTo(40000));
    expect(listened(), greaterThanOrEqualTo(30000));
  });

  test('the timeout puts the position back to the load start and saves '
      'nothing', () {
    scenario((async) {
      load(async, s(25));
      phantom(async, s(25), 29);
      async.elapse(const Duration(seconds: 5));
      expect(player.state.error, isA<AudioStartTimeout>());
      expect(player.state.position, s(25));
      unawaited(tracker.flush());
      async.flushMicrotasks();
      expect(states.savePositionCalls, isEmpty);
      expect(history.recorded, isEmpty);
    });
    expect(listened(), 0);
  });

  test('a downloaded file is saved and counted as before', () {
    final files = FakeLocalEpisodeFiles({
      (podcast.feedUrl, 'A'): '/private/dl/a.mp3',
    });
    scenario(files: files, (async) {
      unawaited(player.startAt(podcast, epA, s(25)));
      async.flushMicrotasks();
      audio.setFilePathCompleters.last.complete(const Duration(minutes: 30));
      async.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      for (var i = 1; i <= 40; i++) {
        audio.positionCtl.add(s(25 + i));
        async.elapse(sec);
      }
      expect(player.state.audioStarted, isTrue);
      expect(states.savePositionCalls.last.$3, s(65));
      expect(history.recorded, hasLength(1));
    });
    expect(listened(), greaterThanOrEqualTo(30000));
  });

  test('a phantom position inside the outro does not complete the episode', () {
    fakeAsync((async) {
      final audio = ControlledAudio();
      final settings = FakePodcastPlaybackSettingsRepository()
        ..seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(skipOutroSeconds: 60),
        );
      final player = JustAudioEpisodePlayer(
        audio: audio,
        podcastSettings: settings,
      );
      async.flushMicrotasks();
      unawaited(player.startAt(podcast, epA, s(25)));
      async.flushMicrotasks();
      audio.setUrlCompleters.last.complete(const Duration(minutes: 10));
      audio.durationCtl.add(const Duration(minutes: 10));
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.bufferedCtl.add(s(25));
      audio.positionCtl.add(const Duration(minutes: 9, seconds: 30));
      async.flushMicrotasks();
      expect(player.state.audioStarted, isFalse);
      expect(player.state.completed, isFalse);

      // Real data arrives: the outro applies as before.
      audio.bufferedCtl.add(const Duration(minutes: 10));
      audio.positionCtl.add(const Duration(minutes: 9, seconds: 31));
      async.flushMicrotasks();
      expect(player.state.completed, isTrue);
      unawaited(player.dispose());
      async.flushMicrotasks();
    });
  });

  test('local handover persists', () {
    scenario(files: FakeLocalEpisodeFiles({(podcast.feedUrl, 'A'): '/a'}), (a) {
      audio.setFilePathError = StateError('temporary');
      load(a, s(25));
      final next = ControlledAudio();
      unawaited(player.handOver(JustAudioEngine(audio: next)));
      a.flushMicrotasks();
      next.setFilePathCompleters.single.complete(s(600));
      a.flushMicrotasks();
      next.stateCtl.add(PlayerState(true, ProcessingState.ready));
      next.positionCtl.add(s(40));
      a.flushMicrotasks();
      expect(states.savePositionCalls, isNotEmpty);
    });
  });

  test('a local file handed over to a stream is gated until data arrives', () {
    scenario(files: FakeLocalEpisodeFiles({(podcast.feedUrl, 'A'): '/a'}), (a) {
      unawaited(player.startAt(podcast, epA, s(25)));
      a.flushMicrotasks();
      audio.setFilePathCompleters.single.complete(s(600));
      a.flushMicrotasks();
      expect(player.state.audioStarted, isTrue);

      // The file is gone for the new engine and the standard one: it streams.
      audio.setFilePathError = StateError('gone');
      final next = ControlledAudio()..setFilePathError = StateError('gone');
      unawaited(player.handOver(JustAudioEngine(audio: next)));
      a.flushMicrotasks();
      audio.setUrlCompleters.single.complete(s(600));
      a.flushMicrotasks();
      expect(player.state.audioStarted, isFalse);
      phantom(a, s(25), 20);
      unawaited(tracker.flush());
      a.flushMicrotasks();
      expect(states.savePositionCalls, isEmpty);

      play(a, s(45), 10);
      expect(player.state.audioStarted, isTrue);
      expect(states.savePositionCalls, isNotEmpty);
    });
  });

  test('a phantom completed before the start is ignored', () {
    scenario((a) {
      load(a, s(25));
      audio.stateCtl.add(PlayerState(false, ProcessingState.completed));
      a.flushMicrotasks();
      expect(player.state.completed, isFalse);
      expect(states.markPlayedCalls, isEmpty);
      play(a, s(25), 5);
      expect(player.state.completed, isFalse);
    });
  });

  test('the intro skip is counted once the audio started, not before', () {
    scenario(settings: const PodcastPlaybackSettings(skipIntroSeconds: 30), (
      a,
    ) {
      unawaited(player.play(podcast, epA));
      a.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 10));
      a.flushMicrotasks();
      expect(player.state.skipped, s(30));
      expect(player.state.audioStarted, isFalse);
      unawaited(accumulator.flush());
      a.flushMicrotasks();
      expect(stats.batches, isEmpty);

      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      play(a, s(30), 3);
      unawaited(accumulator.flush());
      a.flushMicrotasks();
      expect(stats.totals.values.fold(0, (x, v) => x + v[2]), 30000);
    });
  });

  test('a restored start inside the outro still marks the episode played', () {
    scenario(settings: const PodcastPlaybackSettings(skipOutroSeconds: 60), (
      a,
    ) {
      unawaited(
        player.startAt(podcast, epA, const Duration(minutes: 9, seconds: 30)),
      );
      a.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 10));
      a.flushMicrotasks();
      expect(player.state.completed, isTrue);
      expect(player.state.audioStarted, isFalse);
      expect(states.markPlayedCalls, hasLength(1));
    });
  });

  test('hand-over cannot turn a phantom tick into a restored outro', () {
    scenario(settings: const PodcastPlaybackSettings(skipOutroSeconds: 60), (
      a,
    ) {
      load(a, s(25));
      phantom(a, s(25), 1);
      audio.positionCtl.add(s(1750));
      a.flushMicrotasks();
      unawaited(player.handOver(JustAudioEngine(audio: ControlledAudio())));
      a.flushMicrotasks();
      audio.setUrlCompleters.last.complete(s(1800));
      a.flushMicrotasks();
      expect(player.state.completed, isFalse);
      expect(states.markPlayedCalls, isEmpty);
    });
  });

  test('a seek before the audio starts is kept by a hand-over and a '
      'timeout', () {
    scenario((a) {
      load(a, s(25));
      unawaited(player.seek(s(90)));
      a.flushMicrotasks();
      expect(player.state.audioStarted, isFalse);
      unawaited(player.handOver(JustAudioEngine(audio: ControlledAudio())));
      a.flushMicrotasks();
      expect(audio.initialPositions.last, s(90));
      a.elapse(audioStartTimeout);
      expect(player.state.error, isA<AudioStartTimeout>());
      expect(player.state.position, s(90));
    });
  });

  test('a phantom position of a handed-over stream is not saved when the '
      'next episode loads', () {
    scenario(files: FakeLocalEpisodeFiles({(podcast.feedUrl, 'A'): '/a'}), (a) {
      unawaited(player.startAt(podcast, epA, s(25)));
      a.flushMicrotasks();
      audio.setFilePathCompleters.single.complete(s(600));
      a.flushMicrotasks();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      for (var i = 1; i <= 10; i++) {
        audio.positionCtl.add(s(25 + i));
        a.elapse(sec);
      }
      final saved = states.savePositionCalls.length;
      expect(saved, greaterThan(0));

      audio.setFilePathError = StateError('gone');
      final next = ControlledAudio()..setFilePathError = StateError('gone');
      unawaited(player.handOver(JustAudioEngine(audio: next)));
      a.flushMicrotasks();
      audio.setUrlCompleters.single.complete(s(600));
      a.flushMicrotasks();
      phantom(a, s(35), 20);
      unawaited(player.play(podcast, episode('B')));
      a.flushMicrotasks();
      expect(states.savePositionCalls, hasLength(saved));
    });
  });

  test('a stream that started, a local hand-over and a later stream '
      'hand-over: the stream waits for its own start', () {
    scenario(files: FakeLocalEpisodeFiles({(podcast.feedUrl, 'A'): '/a'}), (a) {
      audio.setFilePathError = StateError('no file yet');
      load(a, s(25));
      play(a, s(25), 3);
      expect(player.state.audioStarted, isTrue);

      // The file works on the new engine: local.
      final local = ControlledAudio();
      unawaited(player.handOver(JustAudioEngine(audio: local)));
      a.flushMicrotasks();
      local.setFilePathCompleters.single.complete(s(600));
      a.flushMicrotasks();
      expect(player.state.audioStarted, isTrue);

      // Then the file is gone and a stream is handed over: not started.
      local.setFilePathError = StateError('gone');
      final other = ControlledAudio()..setFilePathError = StateError('gone');
      unawaited(player.handOver(JustAudioEngine(audio: other)));
      a.flushMicrotasks();
      audio.setUrlCompleters.last.complete(s(600));
      a.flushMicrotasks();
      expect(player.state.audioStarted, isFalse);
    });
  });

  test('the intro skip of a load that timed out is never counted', () {
    scenario(settings: const PodcastPlaybackSettings(skipIntroSeconds: 30), (
      a,
    ) {
      unawaited(player.play(podcast, epA));
      a.flushMicrotasks();
      audio.setUrlCompleters.single.complete(const Duration(minutes: 10));
      a.flushMicrotasks();
      a.elapse(audioStartTimeout);
      expect(player.state.error, isA<AudioStartTimeout>());
      unawaited(accumulator.flush());
      a.flushMicrotasks();
      expect(stats.totals.values.fold(0, (x, v) => x + v[2]), 0);
    });
  });
}
