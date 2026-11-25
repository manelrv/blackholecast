import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../../support/pump_app.dart' show episodeOf, podcastOf;
import 'just_audio_episode_player_test.dart' show ControlledAudio;

void main() {
  for (final (wasPlayed, target) in [
    (true, const Duration(seconds: 13)),
    (false, const Duration(seconds: 13)),
    (true, Duration.zero),
  ]) {
    test('time link $target (previously played: $wasPlayed)', () async {
      const length = Duration(minutes: 4);
      final episode = episodeOf('Pilot', duration: length);
      final podcast = podcastOf('Pilot Feed', episodes: [episode]);
      final feed = podcast.feedUrl;
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final states = DriftEpisodeStateRepository(db);
      if (wasPlayed) {
        await states.markPlayed(feed, episode.guid);
      } else {
        await states.savePosition(
          feed,
          episode.guid,
          const Duration(seconds: 42),
        );
      }
      final audio = ControlledAudio();
      final options = FakePodcastPlaybackSettingsRepository()
        ..seed(feed, const PodcastPlaybackSettings(skipIntroSeconds: 30));
      final player = JustAudioEpisodePlayer(
        audio: audio,
        states: states,
        podcastSettings: options,
      );
      addTearDown(player.dispose);
      final sleep = SleepTimer(player, flush: () async {});
      addTearDown(sleep.dispose);
      final queue = FakeQueueRepository([(podcast, episode)]);
      final advancer = QueueAdvancer(
        player: player,
        queue: queue,
        settings: FakePlaybackSettingsRepository(),
        sleepTimer: sleep,
        podcasts: () => FakePodcastRepository([podcast]),
        states: () => states,
      );
      addTearDown(advancer.dispose);

      final started = advancer.playFrom(podcast, episode, target);
      await player.states.firstWhere((s) => s.episode == episode);
      await pumpEventQueue();
      expect(audio.initialPositions, [target == Duration.zero ? null : target]);
      audio.setUrlCompleters.single.complete(length);
      await started;
      expect(queue.current, isEmpty);
      final after = await states.get(feed, episode.guid);
      expect(
        (after.played, after.playedAt, after.position),
        (false, null, target),
      );
      expect(audio.playCalls, 1);
      expect(player.state.position, target);
      expect(
        audio.seekCalls,
        isEmpty,
        reason: 'an explicit link must not skip the intro',
      );
    });
  }
}
