import 'package:blackholecast/data/player/effect_routing_episode_player.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_chapters.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/local_file_samples.dart';

/// The iOS route chooses the engine by looking the file up *before* the core
/// player loads it (S9: the automatic deletion must not take a file a play is
/// about to read): the router holds a pin from the start of the request.
void main() {
  final local = localFileOf('f1');
  late FakeLocalEpisodeFiles files;
  late FakePlaybackEngine standard;
  late EffectRoutingEpisodePlayer router;

  setUp(() {
    standard = FakePlaybackEngine('standard');
    files = FakeLocalEpisodeFiles({(localFilesFeedUrl, 'f1'): '/files/f1.mp3'});
    final core = JustAudioEpisodePlayer(
      engine: standard,
      states: FakeEpisodeStateRepository(),
      localFiles: files,
      podcastSettings: FakePodcastPlaybackSettingsRepository(),
      chapters: FakeEpisodeChapters(),
    );
    router = EffectRoutingEpisodePlayer(
      core: core,
      effects: FakePlaybackEngine('effects')..appliesEffects = true,
      effectsSource: InMemoryPlaybackEffects(),
      localFiles: files,
      isIos: () => true,
    );
    addTearDown(router.dispose);
  });

  int held() =>
      files.pinCalls.where((c) => c.$1 == 'pin').length -
      files.pinCalls.where((c) => c.$1 == 'unpin').length;

  test('a pin exists before the router reads the path, and the player keeps '
      'one after the router lets go', () async {
    files.gated = true;
    final playing = router.play(local.podcast, local.episode);
    await pumpEventQueue();
    // The lookup is waiting: the file is already held.
    expect(files.events.take(2), ['pin:f1', 'lookup:f1']);
    expect(held(), 1);

    files.gated = false; // the core's own lookup runs freely
    files.gates.first.complete();
    await playing;
    await pumpEventQueue();
    expect(held(), 1, reason: 'the core player holds it while it is loaded');

    await router.unload();
    expect(held(), 0);
  });

  test('a request that is replaced lets its pin go', () async {
    files.gated = true;
    final first = router.play(local.podcast, local.episode);
    await pumpEventQueue();
    final second = router.play(local.podcast, local.episode);
    await pumpEventQueue();
    files.gated = false;
    for (final gate in files.gates) {
      if (!gate.isCompleted) gate.complete();
    }
    await Future.wait([first, second]);
    await pumpEventQueue();
    await router.unload();
    expect(held(), 0);
  });

  test('an episode of a feed adds no pin of its own', () async {
    final feed = Uri.parse('https://a.test/feed');
    final other = FakeLocalEpisodeFiles({(feed, 'one'): '/f/one.mp3'});
    final core = JustAudioEpisodePlayer(
      engine: standard,
      states: FakeEpisodeStateRepository(),
      localFiles: other,
      podcastSettings: FakePodcastPlaybackSettingsRepository(),
      chapters: FakeEpisodeChapters(),
    );
    final r = EffectRoutingEpisodePlayer(
      core: core,
      effects: FakePlaybackEngine('effects')..appliesEffects = true,
      effectsSource: InMemoryPlaybackEffects(),
      localFiles: other,
      isIos: () => true,
    );
    addTearDown(r.dispose);
    final podcast = Podcast(feedUrl: feed, title: 'A');
    final episode = Episode(
      guid: 'one',
      title: 'one',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/one.mp3')),
    );
    await r.play(podcast, episode);
    await pumpEventQueue();
    expect(other.pinCalls.where((c) => c.$1 == 'pin').length, 1);
  });
}
