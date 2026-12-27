import 'package:blackholecast/data/player/effect_routing_episode_player.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/episode_player.dart'
    show LocalFileUnavailable;
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/l10n/generated/app_localizations_en.dart';
import 'package:blackholecast/ui/player/playback_error_text.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_effects.dart';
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
      nativeEngine: () => true,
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
      nativeEngine: () => true,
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
  test('a request whose podcast is replaced before its effects were read '
      'still lets its pin go', () async {
    final settings = FakePodcastPlaybackSettingsRepository();
    final source = InMemoryPlaybackEffects();
    final effects = PodcastEffects(global: source, settings: settings);
    addTearDown(effects.dispose);
    final core = JustAudioEpisodePlayer(
      engine: standard,
      states: FakeEpisodeStateRepository(),
      localFiles: files,
      podcastSettings: settings,
      chapters: FakeEpisodeChapters(),
    );
    final r = EffectRoutingEpisodePlayer(
      core: core,
      effects: FakePlaybackEngine('effects')..appliesEffects = true,
      effectsSource: effects,
      follower: effects,
      localFiles: files,
      nativeEngine: () => true,
    );
    addTearDown(r.dispose);
    final other = Podcast(
      feedUrl: Uri.parse('https://a.test/feed'),
      title: 'A',
    );
    final episode = Episode(
      guid: 'one',
      title: 'one',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/one.mp3')),
    );
    // Both requests start in the same turn: the second replaces the follow of
    // the first before it gets its first value.
    final first = r.play(local.podcast, local.episode);
    final second = r.play(other, episode);
    await Future.wait([first, second]).timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    await r.unload();
    expect(held(), 0);
  });
  group('a pin that is refused (the file is being deleted)', () {
    test('the core player does not release a pin it was refused, and still '
        'releases the one it holds', () async {
      final core = JustAudioEpisodePlayer(
        engine: standard,
        states: FakeEpisodeStateRepository(),
        localFiles: files,
        podcastSettings: FakePodcastPlaybackSettingsRepository(),
        chapters: FakeEpisodeChapters(),
      );
      addTearDown(core.dispose);
      final feed = Uri.parse('https://a.test/feed');
      final granted = Podcast(feedUrl: feed, title: 'A');
      Episode ep(String guid) => Episode(
        guid: guid,
        title: guid,
        enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3')),
      );
      files.refusePin.add('f1');
      await core.play(granted, ep('one'));
      await core.play(local.podcast, local.episode); // refused
      expect(files.pinCalls.where((c) => c.$1 == 'unpin').map((c) => c.$3), [
        'one',
      ]);
      await core.play(granted, ep('one')); // granted again, replaces nothing
      await core.unload();
      expect(files.pinCalls.where((c) => c.$1 == 'unpin').map((c) => c.$3), [
        'one',
        'one',
      ]);
    });
  });
  for (final exact in [false, true]) {
    test(
      'a refused pin reports unavailable without opening audio: $exact',
      () async {
        files.refusePin.add('f1');

        if (exact) {
          await router.startAt(
            local.podcast,
            local.episode,
            const Duration(seconds: 12),
          );
        } else {
          await router.play(local.podcast, local.episode);
        }

        expect(files.lookups, isEmpty);
        expect(standard.loads, isEmpty);
        expect(router.state.error, isNotNull);
        expect(router.state.loading, isFalse);
        expect(router.state.playing, isFalse);

        files.refusePin.clear();
        await router.resume();
        expect(standard.loads.single.$1, 'file');
        await router.unload();
        expect(files.pinCalls.where((c) => c.$1 == 'unpin').map((c) => c.$3), [
          'f1',
        ]);
      },
    );
  }

  group('JustAudioEpisodePlayer, a refused pin', () {
    late JustAudioEpisodePlayer core;
    setUp(() {
      core = JustAudioEpisodePlayer(
        engine: standard,
        states: FakeEpisodeStateRepository(),
        localFiles: files,
        podcastSettings: FakePodcastPlaybackSettingsRepository(),
        chapters: FakeEpisodeChapters(),
      );
      addTearDown(core.dispose);
    });

    for (final exact in [false, true]) {
      test('stops the load before any lookup or engine load and reports the '
          'file unavailable: startAt=$exact', () async {
        files.refusePin.add('f1');
        if (exact) {
          await core.startAt(
            local.podcast,
            local.episode,
            const Duration(seconds: 12),
          );
        } else {
          await core.play(local.podcast, local.episode);
        }
        await pumpEventQueue();

        expect(files.lookups, isEmpty);
        expect(standard.loads, isEmpty);
        expect(standard.playCalls, 0);
        expect(core.state.error, isA<LocalFileUnavailable>());
        expect(core.state.loading, isFalse);
        expect(core.state.playing, isFalse);
        expect(core.state.episode?.guid, 'f1', reason: 'still the one shown');
        expect(files.pinCalls.where((c) => c.$1 == 'unpin'), isEmpty);
      });
    }

    test('a later Resume pins again and loads normally; nothing is released '
        'twice', () async {
      files.refusePin.add('f1');
      await core.play(local.podcast, local.episode);
      files.refusePin.clear();
      await core.resume();
      await pumpEventQueue();
      expect(core.state.error, isNull);
      expect(standard.loads.single.$1, 'file');
      await core.unload();
      expect(files.pinCalls.where((c) => c.$1 == 'unpin').map((c) => c.$3), [
        'f1',
      ]);
    });

    test('an episode that is loaded keeps playing nothing else: the refused '
        'file replaces it with the error, and the old pin goes', () async {
      final feed = Uri.parse('https://a.test/feed');
      final podcast = Podcast(feedUrl: feed, title: 'A');
      final other = Episode(
        guid: 'one',
        title: 'one',
        enclosure: Enclosure(url: Uri.parse('https://cdn.test/one.mp3')),
      );
      files = FakeLocalEpisodeFiles({
        (feed, 'one'): '/f/one.mp3',
        (localFilesFeedUrl, 'f1'): '/files/f1.mp3',
      });
      core = JustAudioEpisodePlayer(
        engine: standard,
        states: FakeEpisodeStateRepository(),
        localFiles: files,
        podcastSettings: FakePodcastPlaybackSettingsRepository(),
        chapters: FakeEpisodeChapters(),
      );
      addTearDown(core.dispose);
      await core.play(podcast, other);
      await pumpEventQueue();
      final loadsBefore = standard.loads.length;
      files.refusePin.add('f1');
      await core.play(local.podcast, local.episode);
      await pumpEventQueue();
      expect(standard.loads.length, loadsBefore, reason: 'no engine load');
      expect(core.state.error, isA<LocalFileUnavailable>());
      expect(core.state.playing, isFalse);
      expect(files.pinCalls.where((c) => c.$1 == 'unpin').map((c) => c.$3), [
        'one',
      ]);
    });
  });
  test('the unavailable error is shown with the normal player error text', () {
    final l10n = AppLocalizationsEn();
    expect(
      playbackErrorText(l10n, const LocalFileUnavailable()),
      l10n.playerError,
    );
  });
}
