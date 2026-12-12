import 'dart:async';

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
  }) {
    fakeAsync((async) {
      audio = ControlledAudio();
      player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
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
}
