import 'dart:async';

import 'package:blackholecast/data/player/effect_routing_episode_player.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_episode_chapters.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import 'just_audio_episode_player_test.dart' show ControlledAudio;

/// Skipping sponsor chapters in the player core (D23, S2).
void main() {
  late ControlledAudio audio;
  late FakePodcastPlaybackSettingsRepository settings;
  late FakeEpisodeStateRepository states;
  late FakeEpisodeChapters finder;
  late JustAudioEpisodePlayer player;

  final feed = Uri.parse('https://a.test/feed');
  final alpha = Podcast(feedUrl: feed, title: 'A');
  final one = Episode(
    guid: 'one',
    title: 'one',
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/one.mp3')),
  );
  const tenMinutes = Duration(minutes: 10);
  const on = PodcastPlaybackSettings(skipSponsorChapters: true);
  Duration s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

  final standard = [
    const Chapter(start: Duration.zero, title: 'Intro'),
    const Chapter(start: Duration(seconds: 60), title: 'Ad break'),
    const Chapter(start: Duration(seconds: 120), title: 'Main'),
  ];

  setUp(() {
    audio = ControlledAudio()..dataOnLoad = true;
    settings = FakePodcastPlaybackSettingsRepository();
    states = FakeEpisodeStateRepository();
    finder = FakeEpisodeChapters()..set(feed, 'one', standard);
    player = JustAudioEpisodePlayer(
      audio: audio,
      states: states,
      podcastSettings: settings,
      chapters: finder,
    );
    addTearDown(player.dispose);
  });

  Future<void> start({Duration duration = tenMinutes}) async {
    final f = player.play(alpha, one);
    await pumpEventQueue();
    audio.setUrlCompleters.last.complete(duration);
    await f;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.durationCtl.add(duration);
    await pumpEventQueue();
  }

  Future<void> at(Duration position) async {
    audio.positionCtl.add(position);
    await pumpEventQueue();
  }

  group('entering a sponsor chapter by playing', () {
    test('jumps to the chapter end and counts the skipped time', () async {
      settings.seed(feed, on);
      await start();
      await at(s(59.8));
      expect(audio.seekCalls, isEmpty);
      await at(s(60.2));
      expect(audio.seekCalls, [s(120)]);
      expect(player.state.position, s(120));
      expect(player.state.skipped, s(59.8));
      expect(player.state.seekCount, 1, reason: 'a jump, not playback');
      final skip = player.state.sponsorSkip!;
      expect([skip.start, skip.end], [s(60), s(120)]);
    });

    test('off by default and when the setting is off', () async {
      await start();
      await at(s(59.8));
      await at(s(60.2));
      expect(audio.seekCalls, isEmpty);
      expect(player.state.sponsorSkip, isNull);
      expect(player.state.skipped, Duration.zero);
    });

    test('turning it on while playing before the chapter applies', () async {
      await start();
      await at(s(30));
      settings.seed(feed, on);
      await pumpEventQueue();
      await at(s(59.9));
      await at(s(60.1));
      expect(audio.seekCalls, [s(120)]);
    });

    test(
      'turning it on while inside a sponsor chapter does not jump',
      () async {
        await start();
        await at(s(59.9));
        await at(s(70));
        settings.seed(feed, on);
        await pumpEventQueue();
        await at(s(71));
        expect(audio.seekCalls, isEmpty);
      },
    );

    test('it jumps once, even when more positions arrive during it', () async {
      settings.seed(feed, on);
      await start();
      await at(s(59.9));
      await at(s(60.1));
      await at(s(60.3));
      await at(s(60.5));
      expect(audio.seekCalls, hasLength(1));
      expect(player.state.sponsorSkip!.serial, 1);
    });

    test(
      'speed does not matter: bigger steps still jump, in source time',
      () async {
        settings.seed(feed, on);
        await player.setSpeed(2.0);
        await start();
        await at(s(58));
        await at(s(62));
        expect(audio.seekCalls, [s(120)]);
        expect(player.state.skipped, s(58));
      },
    );

    test('consecutive sponsor chapters are one jump', () async {
      finder.set(feed, 'one', [
        const Chapter(start: Duration.zero, title: 'Intro'),
        const Chapter(start: Duration(seconds: 60), title: 'Ad'),
        const Chapter(start: Duration(seconds: 90), title: 'Sponsor'),
        const Chapter(start: Duration(seconds: 120), title: 'Main'),
      ]);
      settings.seed(feed, on);
      await start();
      await at(s(59.9));
      await at(s(60.1));
      expect(audio.seekCalls, [s(120)]);
    });

    test(
      'a failing engine seek leaves things as they were, no retry',
      () async {
        settings.seed(feed, on);
        await start();
        audio.seekError = StateError('no');
        await at(s(59.9));
        await at(s(60.1));
        await at(s(60.3));
        expect(audio.seekCalls, hasLength(1));
        expect(player.state.skipped, Duration.zero);
        expect(player.state.sponsorSkip, isNull);
        expect(player.state.error, isNull);
      },
    );

    test('a new load forgets the skip', () async {
      settings.seed(feed, on);
      await start();
      await at(s(59.9));
      await at(s(60.1));
      await start();
      expect(player.state.sponsorSkip, isNull);
      await at(s(59.9));
      await at(s(60.1));
      expect(
        audio.seekCalls,
        hasLength(2),
        reason: 'skips again in a new load',
      );
    });
  });

  group('not by playing into it', () {
    test('an explicit seek into the chapter stays', () async {
      settings.seed(feed, on);
      await start();
      await player.seek(s(90));
      audio.seekCalls.clear();
      await at(s(90.2));
      await at(s(95));
      expect(audio.seekCalls, isEmpty);
      expect(player.state.skipped, Duration.zero);
    });

    test('a seek to the chapter start (a chapter tap), even a few ms early, '
        'stays', () async {
      settings.seed(feed, on);
      await start();
      await player.seek(s(60));
      audio.seekCalls.clear();
      await at(s(59.99));
      await at(s(60.2));
      expect(audio.seekCalls, isEmpty);
    });

    test(
      'a seek before the chapter still skips it when playing into it',
      () async {
        settings.seed(feed, on);
        await start();
        await player.seek(s(30));
        audio.seekCalls.clear();
        await at(s(59.9));
        await at(s(60.1));
        expect(audio.seekCalls, [s(120)]);
      },
    );

    test('a saved position inside the chapter resumes there', () async {
      settings.seed(feed, on);
      states.seed(feed, 'one', EpisodeState(position: s(90)));
      await start();
      await at(s(90.2));
      await at(s(95));
      expect(audio.seekCalls, isEmpty);
    });

    test(
      'chapters that arrive late while inside the chapter do not jump',
      () async {
        final gate = Completer<void>();
        finder.loadGate = gate.future;
        settings.seed(feed, on);
        states.seed(feed, 'one', EpisodeState(position: s(50)));
        await start();
        await at(s(55));
        await at(s(65));
        gate.complete();
        await pumpEventQueue();
        expect(player.state.chapters, isNotEmpty);
        await at(s(66));
        expect(audio.seekCalls, isEmpty);
      },
    );

    test(
      'chapters that arrive late before the chapter still skip it',
      () async {
        final gate = Completer<void>();
        finder.loadGate = gate.future;
        settings.seed(feed, on);
        states.seed(feed, 'one', EpisodeState(position: s(20)));
        await start();
        await at(s(25));
        gate.complete();
        await pumpEventQueue();
        await at(s(59.9));
        await at(s(60.1));
        expect(audio.seekCalls, contains(s(120)));
      },
    );

    test(
      'an episode that begins with a sponsor chapter skips it from 0',
      () async {
        finder.set(feed, 'one', [
          const Chapter(start: Duration.zero, title: 'Sponsors'),
          const Chapter(start: Duration(seconds: 45), title: 'Show'),
        ]);
        settings.seed(feed, on);
        await start();
        await at(s(0.2));
        expect(audio.seekCalls, [s(45)]);
        expect(player.state.skipped, s(45));
      },
    );
  });

  group('undo', () {
    test('seeking back to the chapter start does not skip it again', () async {
      settings.seed(feed, on);
      await start();
      await at(s(59.9));
      await at(s(60.1));
      final skip = player.state.sponsorSkip!;
      await player.seek(skip.start);
      audio.seekCalls.clear();
      await at(s(60));
      await at(s(61));
      await at(s(100));
      expect(audio.seekCalls, isEmpty);
      expect(player.state.position, s(100));
      expect(player.state.skipped, s(59.9), reason: 'not taken back');
    });

    test('still not skipped when it is reached again by playing', () async {
      settings.seed(feed, on);
      await start();
      await at(s(59.9));
      await at(s(60.1));
      await player.seek(s(60));
      await player.seek(s(30));
      audio.seekCalls.clear();
      await at(s(59.9));
      await at(s(60.1));
      expect(audio.seekCalls, isEmpty);
    });
  });

  group('the last chapter is a sponsor', () {
    final tail = [
      const Chapter(start: Duration.zero, title: 'Main'),
      const Chapter(start: Duration(seconds: 500), title: 'Sponsors'),
    ];

    test(
      'reaching it ends the episode, counting the rest as skipped',
      () async {
        finder.set(feed, 'one', tail);
        settings.seed(feed, on);
        await start();
        await at(s(499.9));
        await at(s(500.1));
        expect(player.state.completed, isTrue);
        expect(player.state.playing, isFalse);
        expect(player.state.skipped, s(99.9));
        expect(audio.pauseCalls, greaterThan(0));
        expect(audio.seekCalls, isEmpty, reason: 'no seek to the very end');
        expect(player.state.sponsorSkip!.end, tenMinutes);
        expect(
          player.state.sponsorSkip!.undoable,
          isFalse,
          reason: 'nothing to jump back within this load',
        );
      },
    );

    test('with an outro the end is counted once', () async {
      finder.set(feed, 'one', tail);
      settings.seed(
        feed,
        const PodcastPlaybackSettings(
          skipSponsorChapters: true,
          skipOutroSeconds: 30,
        ),
      );
      await start();
      await at(s(499.9));
      await at(s(500.1));
      expect(player.state.completed, isTrue);
      expect(player.state.skipped, s(99.9));
      await at(s(580));
      expect(player.state.skipped, s(99.9), reason: 'the outro adds nothing');
    });

    test(
      'a sponsor chapter running into the outro zone ends the episode',
      () async {
        finder.set(feed, 'one', [
          const Chapter(start: Duration.zero, title: 'Main'),
          const Chapter(start: Duration(seconds: 540), title: 'Ad'),
          const Chapter(start: Duration(seconds: 580), title: 'Credits'),
        ]);
        settings.seed(
          feed,
          const PodcastPlaybackSettings(
            skipSponsorChapters: true,
            skipOutroSeconds: 30,
          ),
        );
        await start();
        await at(s(539.9));
        await at(s(540.1));
        expect(player.state.completed, isTrue);
        expect(player.state.skipped, s(59.9));
      },
    );

    test('playing it again after the end starts over', () async {
      finder.set(feed, 'one', tail);
      settings.seed(feed, on);
      await start();
      await at(s(499.9));
      await at(s(500.1));
      final loads = audio.setUrlCompleters.length;
      unawaited(player.resume());
      await pumpEventQueue();
      expect(audio.setUrlCompleters, hasLength(loads + 1));
      expect(player.state.position, Duration.zero);
    });
  });

  test('an iOS effects engine (router) skips through the same core', () async {
    final std = FakePlaybackEngine('standard');
    final fx = FakePlaybackEngine('effects')..appliesEffects = true;
    final files = FakeLocalEpisodeFiles({(feed, 'one'): '/f/one.mp3'});
    final core = JustAudioEpisodePlayer(
      engine: std,
      states: states,
      localFiles: files,
      podcastSettings: settings,
      chapters: finder,
    );
    final source = InMemoryPlaybackEffects()
      ..set(const PlaybackEffects(trim: TrimLevel.light));
    final router = EffectRoutingEpisodePlayer(
      core: core,
      effects: fx,
      effectsSource: source,
      localFiles: files,
      nativeEngine: () => true,
    );
    addTearDown(router.dispose);
    settings.seed(feed, on);
    await router.play(alpha, one);
    await pumpEventQueue();
    expect(core.engine, same(fx));
    fx.statusCtl.add(const EngineStatus(playing: true));
    await pumpEventQueue();
    fx.positionCtl.add(s(59.9));
    await pumpEventQueue();
    fx.positionCtl.add(s(60.1));
    await pumpEventQueue();
    expect(fx.seeks, contains(s(120)));
    expect(std.seeks, isEmpty);
    expect(router.state.sponsorSkip, isNotNull);
    expect(router.state.skipped, s(59.9));
  });
}
