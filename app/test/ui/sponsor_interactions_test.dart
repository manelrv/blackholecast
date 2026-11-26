import 'package:blackholecast/data/player/android_effects.dart';
import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../data/player/just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;
import '../support/fake_episode_chapters.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_history_repository.dart';
import '../support/fake_listening_stats_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/pump_app.dart';

class Android extends Fake implements AndroidEffects {
  @override
  Future<void> setBoost(bool enabled) async {}
  @override
  Future<void> setSkipSilence(bool enabled) async {}
  @override
  Future<Duration> skippedSilence() async => Duration.zero;
}

void main() {
  const start = Duration(minutes: 1);
  const end = Duration(minutes: 2);
  const length = Duration(minutes: 3);
  final current = episode('ep');
  final next = episode('next');
  late ControlledAudio audio;
  late JustAudioEpisodePlayer player;
  late FakePodcastPlaybackSettingsRepository settings;

  void configure({bool tail = false, bool android = false, bool on = true}) {
    audio = ControlledAudio();
    settings = FakePodcastPlaybackSettingsRepository()
      ..seed(podcast.feedUrl, PodcastPlaybackSettings(skipSponsorChapters: on));
    player = JustAudioEpisodePlayer(
      audio: audio,
      engine: android
          ? JustAudioEngine(
              audio: audio,
              android: Android(),
              effects: InMemoryPlaybackEffects(),
            )
          : null,
      chapters: FakeEpisodeChapters()
        ..set(podcast.feedUrl, current.guid, [
          const Chapter(start: Duration.zero, title: 'Main'),
          const Chapter(start: start, title: 'Sponsor'),
          if (!tail) const Chapter(start: end, title: 'More'),
        ]),
      podcastSettings: settings,
    );
    addTearDown(player.dispose);
  }

  test(
    'S2 Android effects engine independently skips after a live speed change',
    () async {
      configure(android: true);
      final load = player.play(podcast, current);
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(length);
      await load;
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      await pumpEventQueue();
      audio.positionCtl.add(const Duration(seconds: 58));
      await pumpEventQueue();
      await player.setSpeed(2);
      audio.positionCtl.add(const Duration(seconds: 62));
      await pumpEventQueue();
      expect(player.state.effectsApplied, isTrue);
      expect(player.state.speed, 2);
      expect(audio.seekCalls, [end]);
      expect(player.state.skipped, const Duration(seconds: 58));
      expect(player.state.seekCount, 1);
    },
  );

  for (final on in [false, true]) {
    testWidgets(
      'S2 final sponsor: queue advances, notice without Undo (skip=$on)',
      (tester) async {
        configure(tail: true, on: on);
        final queue = FakeQueueRepository([(podcast, next)]);
        final preferences = FakePlaybackSettingsRepository(
          const PlaybackSettings(autoplayQueue: true),
        );
        final podcasts = FakePodcastRepository([podcast]);
        final states = FakeEpisodeStateRepository();
        final sleep = SleepTimer(player, flush: () async {});
        addTearDown(sleep.dispose);
        final advancer = QueueAdvancer(
          player: player,
          queue: queue,
          settings: preferences,
          sleepTimer: sleep,
          podcasts: () => podcasts,
          states: () => states,
        );
        addTearDown(advancer.dispose);
        await pumpApp(
          tester,
          podcasts,
          player: player,
          settings: preferences,
          queue: queue,
          podcastPlayback: settings,
          episodeStates: states,
          overrides: [
            historyRepositoryProvider.overrideWithValue(
              FakeHistoryRepository(),
            ),
            listeningStatsRepositoryProvider.overrideWithValue(
              FakeListeningStatsRepository(),
            ),
          ],
        );
        final load = player.play(podcast, current);
        await tester.pump();
        audio.setUrlCompleters.single.complete(length);
        await load;
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        audio.positionCtl.add(const Duration(milliseconds: 59900));
        await tester.pump();
        audio.positionCtl.add(const Duration(milliseconds: 60100));
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
        await tester.pump();
        if (audio.setUrlCompleters.length > 1) {
          audio.setUrlCompleters.last.complete(length);
        }
        await tester.pump(const Duration(milliseconds: 500));
        if (!on) {
          expect(player.state.episode?.guid, current.guid);
          expect(queue.current.single.episode.guid, next.guid);
          expect(find.text('Sponsor skipped'), findsNothing);
          return;
        }
        // The final sponsor span completes the episode: the queue goes on and
        // the notice has no Undo (there is nothing left to jump back within
        // this load).
        expect(find.text('Sponsor skipped'), findsOneWidget);
        expect(find.text('Undo'), findsNothing);
        expect(player.state.episode?.guid, next.guid);
        expect(queue.current, isEmpty);
      },
    );
  }
  test('S2 autoplay advances after a final sponsor span', () async {
    configure(tail: true);
    final queue = FakeQueueRepository([(podcast, next)]);
    final sleep = SleepTimer(player, flush: () async {});
    addTearDown(sleep.dispose);
    final advancer = QueueAdvancer(
      player: player,
      queue: queue,
      settings: FakePlaybackSettingsRepository(
        const PlaybackSettings(autoplayQueue: true),
      ),
      sleepTimer: sleep,
      podcasts: () => FakePodcastRepository([]),
      states: FakeEpisodeStateRepository.new,
    );
    addTearDown(advancer.dispose);
    final load = player.play(podcast, current);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(length);
    await load;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.positionCtl.add(const Duration(milliseconds: 59900));
    await pumpEventQueue();
    audio.positionCtl.add(const Duration(milliseconds: 60100));
    await pumpEventQueue();
    expect(player.state.episode?.guid, next.guid);
    expect(queue.current, isEmpty);
  });
}
