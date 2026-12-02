import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/clip_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/listening_history_recorder.dart';
import 'package:blackholecast/domain/listening_stats_accumulator.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_history_repository.dart';
import '../support/fake_listening_stats_repository.dart';

/// A highlight clip is a preview (discovery T3): it never changes the
/// episode's saved position or played state, adds no history entry and no
/// statistics, and leaves the player at the resume point. Run through the
/// real observers (progress tracker, history recorder, statistics).
void main() {
  final feed = Uri.parse('https://a.test/feed');
  final podcast = Podcast(feedUrl: feed, title: 'P');
  Episode episode(String guid) => Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3')),
  );
  final e1 = episode('e1');
  final e2 = episode('e2');
  const clip = Soundbite(
    start: Duration(seconds: 100),
    duration: Duration(seconds: 40),
  );
  Duration s(int seconds) => Duration(seconds: seconds);

  late FakeEpisodePlayer player;
  late FakeEpisodeStateRepository states;
  late FakeHistoryRepository history;
  late FakeListeningStatsRepository stats;
  late ClipController clips;
  late ListeningProgressTracker tracker;
  late ListeningHistoryRecorder recorder;
  late ListeningStatsAccumulator accumulator;

  setUp(() {
    player = FakeEpisodePlayer();
    states = FakeEpisodeStateRepository();
    history = FakeHistoryRepository();
    stats = FakeListeningStatsRepository();
    clips = ClipController(player, states: () => states);
    tracker = ListeningProgressTracker(player, states, clips: clips);
    recorder = ListeningHistoryRecorder(player, history, clips: clips);
    accumulator = ListeningStatsAccumulator(player, stats, clips: clips);
  });
  tearDown(() async {
    await tracker.dispose();
    await recorder.dispose();
    await accumulator.dispose();
    await clips.dispose();
  });

  Future<void> tick(int seconds) async {
    player.emit(player.state.copyWith(position: s(seconds)));
    await pumpEventQueue();
  }

  /// Listens through the clip, one second at a time, to its end and past it.
  Future<void> playOut() async {
    for (var t = 100; t <= 141 && player.state.playing; t++) {
      await tick(t);
    }
  }

  Future<void> expectNothingCounted() async {
    await tracker.flush();
    await accumulator.flush();
    await recorder.flush();
    expect(states.savePositionCalls, isEmpty);
    expect(states.markPlayedCalls, isEmpty);
    expect(states.markUnplayedCalls, isEmpty);
    expect(history.recorded, isEmpty);
    expect(stats.batches, isEmpty);
  }

  test('a clip on an episode that is not loaded: nothing saved, recorded or '
      'counted; the player ends paused at the saved position', () async {
    states.seed(feed, 'e1', EpisodeState(position: s(2400)));
    await clips.play(podcast, e1, clip);
    await pumpEventQueue();
    expect(player.state.playing, isTrue);
    await playOut();

    expect(player.state.playing, isFalse);
    expect(player.state.position, s(2400));
    expect(clips.active, isNull);
    await expectNothingCounted();
    final saved = await states.get(feed, 'e1');
    expect(saved.position, s(2400));
    expect(saved.played, isFalse);
  });

  test('a played episode stays played and the player ends at zero', () async {
    states.seed(
      feed,
      'e1',
      EpisodeState(played: true, playedAt: DateTime.utc(2026, 1, 1)),
    );
    await clips.play(podcast, e1, clip);
    await pumpEventQueue();
    await playOut();
    expect(player.state.position, Duration.zero);
    await expectNothingCounted();
    expect((await states.get(feed, 'e1')).played, isTrue);
  });

  test('on the loaded episode the clip restores the position it had and '
      'saves nothing', () async {
    states.seed(feed, 'e1', EpisodeState(position: s(598)));
    await player.play(podcast, e1);
    await tick(600);
    // The listening before the clip may have been saved already; only what the
    // clip does is under test.
    await tracker.flush();
    await accumulator.flush();
    await recorder.flush();
    states.savePositionCalls.clear();
    history.recorded.clear();
    stats.batches.clear();
    await clips.play(podcast, e1, clip);
    await pumpEventQueue();
    await playOut();

    expect(player.state.playing, isFalse);
    expect(player.state.position, s(600));
    await tracker.flush();
    expect(states.savePositionCalls, isEmpty);
    expect(states.markPlayedCalls, isEmpty);
    expect(history.recorded, isEmpty);
    await accumulator.flush();
    expect(stats.batches, isEmpty);
  });

  test('a paused clip saves nothing, even when the app flushes', () async {
    states.seed(feed, 'e1', EpisodeState(position: s(2400)));
    await clips.play(podcast, e1, clip);
    await pumpEventQueue();
    await tick(110);
    await player.pause();
    await pumpEventQueue();
    await expectNothingCounted();
    expect(clips.active, isNotNull);
  });

  test('tapping play on the normal player after a pause takes over: normal '
      'saving resumes from that moment', () async {
    states.seed(feed, 'e1', EpisodeState(position: s(2400)));
    await clips.play(podcast, e1, clip);
    await pumpEventQueue();
    await tick(110);
    await player.pause();
    await pumpEventQueue();
    await player.resume();
    await pumpEventQueue();
    expect(clips.active, isNull);
    // It keeps playing past the clip's end and is not paused.
    for (var t = 111; t <= 160; t++) {
      await tick(t);
    }
    expect(player.state.playing, isTrue);
    await tracker.flush();
    expect(states.savePositionCalls, isNotEmpty);
    expect(states.savePositionCalls.last.$3, s(160));
    expect(states.savePositionCalls.every((c) => c.$3 >= s(110)), isTrue);
  });

  test(
    'the controller resumes its own paused clip without ending it',
    () async {
      states.seed(feed, 'e1', EpisodeState(position: s(2400)));
      await clips.play(podcast, e1, clip);
      await pumpEventQueue();
      await tick(110);
      await player.pause();
      await pumpEventQueue();
      await clips.resume();
      await pumpEventQueue();
      expect(clips.active, isNotNull);
      await tick(141);
      await pumpEventQueue();
      expect(player.state.playing, isFalse);
      expect(player.state.position, s(2400));
      await expectNothingCounted();
    },
  );

  test('another episode started during the clip ends it; the clip leaves '
      'nothing for its episode', () async {
    states.seed(feed, 'e1', EpisodeState(position: s(2400)));
    await clips.play(podcast, e1, clip);
    await pumpEventQueue();
    await tick(110);
    await player.play(podcast, e2);
    await pumpEventQueue();
    expect(clips.active, isNull);
    expect(player.state.playing, isTrue);
    await tracker.flush();
    expect(states.savePositionCalls.where((c) => c.$2 == 'e1'), isEmpty);
  });

  test(
    'after the clip, listening normally counts and saves as always',
    () async {
      states.seed(feed, 'e1', EpisodeState(position: s(2400)));
      await clips.play(podcast, e1, clip);
      await pumpEventQueue();
      await playOut();
      await player.resume();
      await pumpEventQueue();
      for (var t = 2401; t <= 2440; t++) {
        await tick(t);
      }
      await tracker.flush();
      expect(states.savePositionCalls.last.$3, s(2440));
      await recorder.flush();
      expect(history.recorded, hasLength(1));
    },
  );

  test(
    'a second clip of the same episode keeps the first resume point',
    () async {
      states.seed(feed, 'e1', EpisodeState(position: s(2400)));
      await clips.play(podcast, e1, clip);
      await pumpEventQueue();
      await tick(110);
      const second = Soundbite(
        start: Duration(seconds: 500),
        duration: Duration(seconds: 10),
      );
      await clips.play(podcast, e1, second);
      await pumpEventQueue();
      for (var t = 500; t <= 511 && player.state.playing; t++) {
        await tick(t);
      }
      expect(player.state.position, s(2400));
      await expectNothingCounted();
    },
  );
}
