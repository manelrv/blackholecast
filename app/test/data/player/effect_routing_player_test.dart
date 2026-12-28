import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;

import 'package:blackholecast/data/player/effect_routing_episode_player.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/native_effects_engine.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_effects.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_audio_engine_channel.dart';
import '../../support/fake_episode_chapters.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';

/// `startAt` and the per-episode choice of audio engine (listen-better, E2).
void main() {
  final podcast = Podcast(
    feedUrl: Uri.parse('https://a.test/feed'),
    title: 'A',
  );
  final ep = Episode(
    guid: 'one',
    title: 'one',
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/one.mp3')),
  );
  const file = '/files/one.mp3';
  const trim = PlaybackEffects(trim: TrimLevel.light);
  const boost = PlaybackEffects(boost: true);

  late FakePlaybackEngine standard;
  late FakePlaybackEngine effects;
  late FakeLocalEpisodeFiles files;
  late FakeEpisodeChapters chapters;
  late FakeEpisodeStateRepository states;
  late FakePodcastPlaybackSettingsRepository settings;
  late InMemoryPlaybackEffects source;
  late JustAudioEpisodePlayer core;

  JustAudioEpisodePlayer makeCore(LocalEpisodeFiles local) =>
      JustAudioEpisodePlayer(
        engine: standard,
        states: states,
        localFiles: local,
        podcastSettings: settings,
        chapters: chapters,
      );

  setUp(() {
    standard = FakePlaybackEngine('standard');
    effects = FakePlaybackEngine('effects')..appliesEffects = true;
    files = FakeLocalEpisodeFiles({
      (podcast.feedUrl, 'one'): file,
      (podcast.feedUrl, 'two'): '/f/two.mp3',
      (Uri.parse('https://b.test/feed'), 'one'): file,
    });
    chapters = FakeEpisodeChapters();
    states = FakeEpisodeStateRepository();
    settings = FakePodcastPlaybackSettingsRepository();
    source = InMemoryPlaybackEffects();
    core = makeCore(files);
  });

  EffectRoutingEpisodePlayer router({
    bool native = true,
    LocalEpisodeFiles? local,
  }) {
    final local2 = local ?? files;
    final r = EffectRoutingEpisodePlayer(
      core: local == null ? core : makeCore(local2),
      effects: effects,
      effectsSource: source,
      localFiles: local2,
      nativeEngine: () => native,
    );
    addTearDown(r.dispose);
    return r;
  }

  Future<void> settle() => pumpEventQueue();

  group('startAt', () {
    test(
      'starts at the given position, without intro or saved state',
      () async {
        settings.seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(skipIntroSeconds: 30),
        );
        states.seed(
          podcast.feedUrl,
          'one',
          const EpisodeState(position: Duration(seconds: 100)),
        );
        await core.startAt(podcast, ep, const Duration(seconds: 50));
        await settle();
        expect(standard.loads, [('file', file, const Duration(seconds: 50))]);
        expect(standard.seeks, isEmpty);
        expect(core.state.position, const Duration(seconds: 50));
        expect(core.state.skipped, Duration.zero);
        expect(standard.playCalls, 1);
      },
    );

    test('at zero starts from the beginning: no intro skip', () async {
      settings.seed(
        podcast.feedUrl,
        const PodcastPlaybackSettings(skipIntroSeconds: 30),
      );
      await core.startAt(podcast, ep, Duration.zero);
      await settle();
      expect(standard.loads.single.$3, isNull);
      expect(standard.seeks, isEmpty);
      expect(core.state.skipped, Duration.zero);
    });
  });

  group('engine choice', () {
    // A platform with the native engine (iOS, macOS), downloaded, effects on
    // -> effects engine; anything else -> standard.
    for (final native in [true, false]) {
      for (final downloaded in [true, false]) {
        for (final fx in [PlaybackEffects.none, trim, boost]) {
          final expectEffects = native && downloaded && fx.active;
          test('native=$native downloaded=$downloaded $fx -> '
              '${expectEffects ? 'effects' : 'standard'}', () async {
            source.set(fx);
            final r = router(
              native: native,
              local: downloaded ? files : FakeLocalEpisodeFiles(),
            );
            await r.play(podcast, ep);
            await settle();
            final used = expectEffects ? effects : standard;
            final other = expectEffects ? standard : effects;
            expect(used.loads, hasLength(1));
            expect(other.loads, isEmpty);
            expect(
              used.loads.single.$1,
              downloaded && expectEffects ? 'file' : isNotNull,
            );
            expect(r.state.effectsApplied, expectEffects);
          });
        }
      }
    }

    // Without the injected check the router follows the platform services:
    // macOS gets the effects engine like iOS; the others stay on the core.
    for (final platform in TargetPlatform.values) {
      for (final downloaded in [true, false]) {
        final expectEffects =
            downloaded &&
            (platform == TargetPlatform.iOS ||
                platform == TargetPlatform.macOS);
        test('platform=${platform.name} downloaded=$downloaded, trim on -> '
            '${expectEffects ? 'effects' : 'standard'}', () async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          source.set(trim);
          final local = downloaded ? files : FakeLocalEpisodeFiles();
          final r = EffectRoutingEpisodePlayer(
            core: makeCore(local),
            effects: effects,
            effectsSource: source,
            localFiles: local,
          );
          addTearDown(r.dispose);
          await r.play(podcast, ep);
          await settle();
          expect(effects.loads, hasLength(expectEffects ? 1 : 0));
          expect(standard.loads, hasLength(expectEffects ? 0 : 1));
          expect(r.state.effectsApplied, expectEffects);
        });
      }
    }

    test('a failing file lookup uses the standard engine', () async {
      source.set(trim);
      files.error = StateError('disk');
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, isEmpty);
      expect(standard.loads, hasLength(1));
    });

    test('startAt chooses the engine by the same rule', () async {
      source.set(boost);
      final r = router();
      await r.startAt(podcast, ep, const Duration(seconds: 7));
      await settle();
      expect(effects.loads, [('file', file, const Duration(seconds: 7))]);
      expect(standard.loads, isEmpty);
    });

    test('effectsApplied follows a hand-over between engines', () async {
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(r.state.effectsApplied, isFalse);
      source.set(trim);
      await settle();
      expect(core.engine, same(effects));
      expect(r.state.effectsApplied, isTrue);
      source.set(PlaybackEffects.none);
      await settle();
      expect(core.engine, same(standard));
      expect(r.state.effectsApplied, isFalse);
    });

    test('the engine left behind is paused when the choice changes', () async {
      final r = router();
      await r.play(podcast, ep);
      await settle();
      final before = standard.pauseCalls;
      source.set(trim);
      final other = Episode(
        guid: 'two',
        title: 'two',
        enclosure: Enclosure(url: Uri.parse('https://cdn.test/two.mp3')),
      );
      await r.play(podcast, other);
      await settle();
      expect(standard.pauseCalls, greaterThan(before));
    });
  });

  test(
    'a local file the effects engine cannot open never streams there',
    () async {
      source.set(trim);
      effects.loadFileError = Exception('cannot open');
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads.map((l) => l.$1), ['file']);
      expect(standard.loads, [('file', file, null)]);
      expect(core.engine, same(standard));
      expect(r.state.error, isNull);
      expect(standard.playCalls, 1);
    },
  );

  group('fallback from the effects engine', () {
    test('a live effects change the engine cannot apply falls back to the '
        'standard engine at the current position, still playing', () async {
      final live = _LiveFake('effects');
      effects = live;
      source.set(trim);
      final r = router();
      await r.play(podcast, ep);
      await settle();
      await live.startedPlaying();
      live.positionCtl.add(const Duration(seconds: 40));
      await settle();
      live.applyError = Exception('native failed');
      source.set(boost);
      await settle();
      expect(live.applyCalls, 1);
      expect(core.engine, same(standard));
      expect(standard.loads, [('file', file, const Duration(seconds: 40))]);
      expect(standard.playCalls, 1);
      expect(r.state.effectsUnavailable, isTrue);
      expect(r.state.effectsApplied, isFalse);
      expect(r.state.error, isNull);
      expect(r.state.loadId, 1);
      // And it stops retrying for this episode.
      source.set(trim);
      await settle();
      expect(live.applyCalls, 1);
      expect(standard.loads, hasLength(1));
    });

    Episode two() => Episode(
      guid: 'two',
      title: 'two',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/two.mp3')),
    );

    test('a file that vanished before the load is never streamed on the '
        'effects engine', () async {
      source.set(trim);
      // The router's lookup finds the file; the core's no longer does.
      files.vanishAfterLookups = 1;
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, isEmpty);
      expect(standard.loads, [('url', 'https://cdn.test/one.mp3', null)]);
      expect(core.engine, same(standard));
      expect(r.state.error, isNull);
      expect(r.state.effectsUnavailable, isTrue);
      expect(standard.playCalls, 1);
    });

    test('a fallback is visible in the state', () async {
      source.set(trim);
      effects.loadFileError = Exception('cannot open');
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(r.state.effectsUnavailable, isTrue);
    });

    for (final code in [
      'engine_config_failed',
      'unsupported_format',
      'output_unavailable',
    ]) {
      test('a native load error ($code) plays the file on the standard engine '
          'without effects, with no error', () async {
        source.set(trim);
        effects.loadFileError = PlatformException(
          code: code,
          message: 'NSInternalInconsistencyException: connect',
        );
        final r = router();
        await r.play(podcast, ep);
        await settle();
        expect(effects.loads, hasLength(1));
        expect(core.engine, same(standard));
        expect(standard.loads, [('file', file, null)]);
        expect(standard.playCalls, 1);
        expect(r.state.error, isNull);
        expect(r.state.effectsUnavailable, isTrue);
        expect(r.state.effectsApplied, isFalse);
      });
    }

    for (final failure in ['load', 'start']) {
      test('a native $failure failure at startAt 40 s plays on the standard '
          'engine at 40 s, with no error', () async {
        source.set(trim);
        const code = 'engine_config_failed';
        if (failure == 'load') {
          effects.loadFileError = PlatformException(code: code);
        } else {
          effects.playError = PlatformException(code: 'engine_start_failed');
        }
        final r = router();
        final seen = <PlaybackState>[];
        final sub = r.states.listen(seen.add);
        addTearDown(sub.cancel);
        await r.startAt(podcast, ep, const Duration(seconds: 40));
        await settle();
        expect(effects.loads, [('file', file, const Duration(seconds: 40))]);
        expect(effects.playCalls, failure == 'start' ? 1 : 0);
        expect(core.engine, same(standard));
        expect(standard.loads, [('file', file, const Duration(seconds: 40))]);
        expect(standard.playCalls, 1);
        expect(r.state.effectsUnavailable, isTrue);
        expect(r.state.effectsApplied, isFalse);
        expect(r.state.error, isNull);
        expect(seen.where((s) => s.error != null), isEmpty);
      });
    }

    group('a failed reconnect after a route change', () {
      Future<EffectRoutingEpisodePlayer> playing() async {
        source.set(trim);
        final r = router();
        await r.play(podcast, ep);
        await settle();
        await effects.startedPlaying();
        effects.positionCtl.add(const Duration(seconds: 40));
        await settle();
        expect(r.state.playing, isTrue);
        return r;
      }

      void expectPausedOnStandard(EffectRoutingEpisodePlayer r) {
        expect(core.engine, same(standard));
        expect(standard.loads, [('file', file, const Duration(seconds: 40))]);
        expect(standard.playCalls, 0, reason: 'never starts audio');
        expect(r.state.playing, isFalse);
        expect(r.state.effectsUnavailable, isTrue);
        expect(r.state.error, isNull);
      }

      const failure = NativeEngineError('engine_reconnect_failed', 'x');

      test('configuration change first: paused, then the failure', () async {
        final r = await playing();
        effects.statusCtl.add(const EngineStatus(playing: false));
        effects.errorCtl.add(failure);
        await settle();
        expectPausedOnStandard(r);
      });

      test('unplug first: the earlier pause, then the failure', () async {
        final r = await playing();
        effects.statusCtl.add(const EngineStatus(playing: false)); // unplug
        await settle();
        effects.positionCtl.add(const Duration(seconds: 40));
        effects.statusCtl.add(const EngineStatus(playing: false));
        effects.errorCtl.add(failure);
        await settle();
        expectPausedOnStandard(r);
      });

      test('even when the failure is seen before any pause', () async {
        final r = await playing();
        effects.errorCtl.add(failure);
        await settle();
        expectPausedOnStandard(r);
      });

      test('a play-time engine failure keeps playing', () async {
        final r = await playing();
        effects.errorCtl.add(const NativeEngineError('read_failed', 'x'));
        await settle();
        expect(core.engine, same(standard));
        expect(standard.playCalls, 1);
        expect(r.state.playing, isTrue);
      });
    });

    test(
      'a session refusal is not an engine failure: it is still reported',
      () async {
        source.set(trim);
        effects.playError = PlatformException(code: 'session_refused');
        final r = router();
        await r.play(podcast, ep);
        await settle();
        expect(core.engine, same(effects));
        expect(standard.loads, isEmpty);
        expect(r.state.error, isNotNull);
      },
    );

    test('an error while playing on the effects engine falls back to the '
        'standard one at the current position, still playing', () async {
      source.set(trim);
      final r = router();
      await r.play(podcast, ep);
      await settle();
      await effects.startedPlaying();
      effects.positionCtl.add(const Duration(seconds: 40));
      await settle();
      // The engine reports the failure, then its stop (that is the native
      // order: the error event comes before the state that follows it).
      effects.errorCtl.add(const NativeEngineError('read_failed', 'x'));
      effects.statusCtl.add(const EngineStatus(playing: false));
      await settle();
      expect(core.engine, same(standard));
      expect(standard.loads, [('file', file, const Duration(seconds: 40))]);
      expect(standard.playCalls, 1);
      expect(r.state.effectsUnavailable, isTrue);
      expect(r.state.error, isNull);
      expect(r.state.loadId, 1);
    });

    test('a normal load is not flagged', () async {
      source.set(trim);
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, hasLength(1));
      expect(r.state.effectsUnavailable, isFalse);
    });

    test('the router stops retrying for that episode: no hand-over when the '
        'effects change, no effects engine on a replay', () async {
      source.set(trim);
      effects.loadFileError = Exception('cannot open');
      final r = router();
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, hasLength(1));
      source.set(boost);
      await settle();
      expect(effects.loads, hasLength(1));
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, hasLength(1));
      expect(standard.loads, hasLength(2));
    });

    test('another episode may use the effects engine again, and the flag '
        'clears with a new load', () async {
      source.set(trim);
      effects.loadFileError = Exception('cannot open');
      final r = router();
      await r.play(podcast, ep);
      await settle();
      effects.loadFileError = null;
      await r.play(podcast, two());
      await settle();
      expect(effects.loads.map((l) => l.$2), [file, '/f/two.mp3']);
      expect(core.engine, same(effects));
      expect(r.state.effectsUnavailable, isFalse);
    });
  });

  group('per-podcast effects (S2, S3)', () {
    final other = Podcast(
      feedUrl: Uri.parse('https://b.test/feed'),
      title: 'B',
    );

    EffectRoutingEpisodePlayer podcastRouter() {
      final fx = PodcastEffects(global: source, settings: settings);
      final c = JustAudioEpisodePlayer(
        engine: standard,
        states: states,
        localFiles: files,
        podcastSettings: settings,
        chapters: chapters,
        effectsFollower: fx,
      );
      final r = EffectRoutingEpisodePlayer(
        core: c,
        effects: effects,
        effectsSource: fx,
        localFiles: files,
        follower: fx,
        nativeEngine: () => true,
      );
      addTearDown(r.dispose);
      addTearDown(fx.dispose);
      return r;
    }

    test('the core (Android path) follows the podcast before the file '
        'loads', () async {
      final fx = PodcastEffects(global: source, settings: settings);
      addTearDown(fx.dispose);
      settings.seed(
        podcast.feedUrl,
        const PodcastPlaybackSettings(voiceBoost: true),
      );
      var seenAtLoad = PlaybackEffects.none;
      standard.onLoad = () => seenAtLoad = fx.current;
      final c = JustAudioEpisodePlayer(
        engine: standard,
        states: states,
        localFiles: files,
        podcastSettings: settings,
        chapters: chapters,
        effectsFollower: fx,
      );
      addTearDown(c.dispose);
      await c.play(podcast, ep);
      await settle();
      expect(seenAtLoad, boost);
    });

    test('a podcast override turns the effects on over a global off', () async {
      settings.seed(
        podcast.feedUrl,
        const PodcastPlaybackSettings(trimLevel: TrimLevel.light),
      );
      final r = podcastRouter();
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, [('file', file, null)]);
      expect(standard.loads, isEmpty);
    });

    test('a podcast override off wins over the global effects', () async {
      source.set(const PlaybackEffects(trim: TrimLevel.strong));
      settings.seed(
        podcast.feedUrl,
        const PodcastPlaybackSettings(trimLevel: TrimLevel.off),
      );
      final r = podcastRouter();
      await r.play(podcast, ep);
      await settle();
      expect(standard.loads, hasLength(1));
      expect(effects.loads, isEmpty);
    });

    test(
      'another podcast without override follows the global effects',
      () async {
        source.set(trim);
        settings.seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(trimLevel: TrimLevel.off),
        );
        final r = podcastRouter();
        await r.play(podcast, ep);
        await settle();
        expect(standard.loads, hasLength(1));
        await r.play(other, ep);
        await settle();
        expect(effects.loads, hasLength(1));
      },
    );

    test('changing the override while its episode plays hands over', () async {
      final r = podcastRouter();
      await r.play(podcast, ep);
      await settle();
      await standard.startedPlaying();
      standard.positionCtl.add(const Duration(seconds: 90));
      await settle();
      expect(effects.loads, isEmpty);
      await settings.setTrimLevel(podcast.feedUrl, TrimLevel.medium);
      await settle();
      expect(effects.loads, [('file', file, const Duration(seconds: 90))]);
      // And back to the global (off) engine when the override goes away.
      await settings.setTrimLevel(podcast.feedUrl, null);
      await settle();
      expect(standard.loads, hasLength(2));
      expect(r.state.position, const Duration(seconds: 90));
    });

    test(
      'the override of a podcast that is not playing changes nothing',
      () async {
        final r = podcastRouter();
        await r.play(podcast, ep);
        await settle();
        await settings.setTrimLevel(other.feedUrl, TrimLevel.strong);
        await settle();
        expect(effects.loads, isEmpty);
        expect(standard.loads, hasLength(1));
        expect(r.state.podcast, podcast);
      },
    );
  });

  group('hand-over when the effects change mid-episode', () {
    Future<EffectRoutingEpisodePlayer> playing() async {
      final r = router();
      await r.play(podcast, ep);
      await settle();
      await standard.startedPlaying();
      standard.positionCtl.add(const Duration(seconds: 120));
      await settle();
      return r;
    }

    test(
      'reloadPaused rebuilds the source on the same engine, paused',
      () async {
        final r = await playing();
        final plays = standard.playCalls;
        await r.reloadPaused();
        await settle();
        expect(standard.loads.last, (
          'file',
          file,
          const Duration(seconds: 120),
        ));
        expect(standard.playCalls, plays);
        expect(effects.loads, isEmpty);
        expect(r.state.playing, isFalse);
      },
    );

    test('the volume follows the episode to the other engine', () async {
      final r = await playing();
      await r.setVolume(0.4);
      expect(standard.volumes, [0.4]);
      source.set(trim);
      await settle();
      expect(effects.volumes, [0.4]);
      await r.setVolume(0.2);
      expect(effects.volumes, [0.4, 0.2]);
      expect(standard.volumes, [0.4]);
    });

    test('continues on the effects engine at the source position', () async {
      final r = await playing();
      source.set(trim);
      await settle();
      expect(effects.loads, [('file', file, const Duration(seconds: 120))]);
      expect(standard.pauseCalls, greaterThan(0));
      expect(effects.playCalls, 1);
      expect(r.state.position, const Duration(seconds: 120));
      // Events of the engine left behind no longer reach the state.
      standard.positionCtl.add(const Duration(seconds: 999));
      await settle();
      expect(r.state.position, const Duration(seconds: 120));
    });

    test(
      'keeps loadId, skipped, seekCount and speed; no restart seen',
      () async {
        settings.seed(
          podcast.feedUrl,
          const PodcastPlaybackSettings(skipIntroSeconds: 30),
        );
        final r = router();
        await r.play(podcast, ep);
        await settle();
        await standard.startedPlaying();
        await r.setSpeed(1.5);
        await r.seek(const Duration(seconds: 200));
        await settle();
        final before = r.state;
        expect(before.skipped, const Duration(seconds: 30));
        expect(before.seekCount, 1);

        final seen = <PlaybackState>[];
        final sub = r.states.listen(seen.add);
        addTearDown(sub.cancel);
        source.set(boost);
        await settle();
        await effects.startedPlaying();

        expect(seen, isNotEmpty);
        for (final s in [...seen, r.state]) {
          expect(s.loadId, before.loadId);
          expect(s.skipped, before.skipped);
          expect(s.seekCount, before.seekCount);
          expect(s.speed, 1.5);
          expect(s.episode, same(ep));
          expect(s.position, const Duration(seconds: 200));
          expect(s.completed, isFalse);
          expect(s.error, isNull);
        }
        // The effects engine got the speed and no intro seek.
        expect(effects.speeds, [1.5]);
        expect(effects.seeks, isEmpty);
        expect(r.state.loading, isFalse);
        expect(r.state.playing, isTrue);
      },
    );

    test('a pause during the replacement load wins', () async {
      final r = await playing();
      final gate = Completer<void>();
      effects.loadGate = gate.future;
      source.set(trim);
      await settle();
      await r.pause();
      gate.complete();
      await settle();
      expect(effects.playCalls, 0);
      expect(r.state.playing, isFalse);
    });

    test('an unload during the replacement load wins: nothing starts, '
        'nothing stays loaded', () async {
      final r = await playing();
      final gate = Completer<void>();
      effects.loadGate = gate.future;
      source.set(trim);
      await settle();
      await r.unload();
      gate.complete();
      await settle();
      expect(effects.playCalls, 0);
      expect(r.state.episode, isNull);
      expect(standard.stopCalls + effects.stopCalls, greaterThan(0));
    });

    test('chapters still loading are kept across a hand-over', () async {
      final found = [const Chapter(start: Duration.zero, title: 'Intro')];
      chapters.set(podcast.feedUrl, 'one', found);
      final gate = Completer<void>();
      chapters.loadGate = gate.future;
      final r = await playing();
      source.set(trim);
      await settle();
      expect(effects.loads, hasLength(1));
      gate.complete();
      await settle();
      expect(r.state.chapters, found);
      expect(chapters.loadCalls, hasLength(1));
    });

    test(
      'a failing hand-over load falls back to the standard engine',
      () async {
        final r = await playing();
        final loadId = r.state.loadId;
        effects.loadFileError = Exception('cannot open');
        source.set(trim);
        await settle();
        expect(effects.loads.map((l) => l.$1), ['file']);
        expect(standard.loads.last, (
          'file',
          file,
          const Duration(seconds: 120),
        ));
        expect(core.engine, same(standard));
        await standard.startedPlaying();
        expect(r.state.error, isNull);
        expect(r.state.loading, isFalse);
        expect(r.state.loadId, loadId);
        expect(r.state.position, const Duration(seconds: 120));
        expect(standard.playCalls, 2);
        expect(r.state.playing, isTrue);
      },
    );

    test('a paused episode stays paused', () async {
      final r = await playing();
      standard.statusCtl.add(const EngineStatus(playing: false));
      await settle();
      source.set(trim);
      await settle();
      expect(effects.loads, hasLength(1));
      expect(effects.playCalls, 0);
      expect(r.state.playing, isFalse);
    });

    test('and back to the standard engine when effects go off', () async {
      final r = await playing();
      source.set(trim);
      await settle();
      effects.positionCtl.add(const Duration(seconds: 300));
      await settle();
      source.set(PlaybackEffects.none);
      await settle();
      expect(standard.loads.last, ('file', file, const Duration(seconds: 300)));
      expect(effects.pauseCalls, greaterThan(0));
      expect(r.state.loadId, 1);
    });

    test('a change that keeps the engine does nothing', () async {
      final r = await playing();
      source.set(trim);
      await settle();
      source.set(boost);
      await settle();
      expect(effects.loads, hasLength(1));
      expect(r.state.loadId, 1);
    });

    test('streaming episodes never hand over', () async {
      final r = router(local: FakeLocalEpisodeFiles());
      await r.play(podcast, ep);
      await settle();
      source.set(trim);
      await settle();
      expect(effects.loads, isEmpty);
      expect(standard.loads, hasLength(1));
    });

    test('nothing loaded: the change only applies to the next play', () async {
      final r = router();
      source.set(trim);
      await settle();
      expect(effects.loads, isEmpty);
      await r.play(podcast, ep);
      await settle();
      expect(effects.loads, hasLength(1));
    });
  });

  test('dispose releases both engines and the effects subscription', () async {
    final r = router();
    await r.dispose();
    expect(standard.disposed, isTrue);
    expect(effects.disposed, isTrue);
    expect(standard.statusCtl.hasListener, isFalse);
    source.set(trim); // must not throw or load
    await settle();
    expect(effects.loads, isEmpty);
  });

  group('trimmed', () {
    test(
      'follows the engine, only grows, and restarts with a new load',
      () async {
        final r = router();
        await r.play(podcast, ep);
        await settle();
        await standard.startedPlaying();
        expect(r.state.trimmed, Duration.zero);
        standard.trimmedCtl.add(const Duration(seconds: 3));
        await settle();
        expect(r.state.trimmed, const Duration(seconds: 3));
        standard.trimmedCtl.add(const Duration(seconds: 1));
        await settle();
        expect(r.state.trimmed, const Duration(seconds: 3));
        await r.play(podcast, ep);
        await settle();
        expect(r.state.trimmed, Duration.zero);
      },
    );

    test('carries over a hand-over: the new engine adds to it', () async {
      final r = router();
      await r.play(podcast, ep);
      await settle();
      await standard.startedPlaying();
      standard.positionCtl.add(const Duration(seconds: 60));
      standard.trimmedCtl.add(const Duration(seconds: 4));
      await settle();
      source.set(trim);
      await settle();
      await effects.startedPlaying();
      expect(r.state.trimmed, const Duration(seconds: 4));
      // The effects engine counts from its own load.
      effects.trimmedCtl.add(const Duration(seconds: 2));
      await settle();
      expect(r.state.trimmed, const Duration(seconds: 6));
      // And back: still cumulative.
      source.set(PlaybackEffects.none);
      await settle();
      expect(r.state.trimmed, const Duration(seconds: 6));
      expect(r.state.loadId, 1);
    });
  });

  group('effects change on the effects engine', () {
    late FakeAudioEngineChannel channel;

    Future<void> playOnNative(PlaybackEffects fx) async {
      source.set(fx);
      channel = FakeAudioEngineChannel();
      final native = NativeEffectsEngine(channel: channel, effects: source);
      final r = EffectRoutingEpisodePlayer(
        core: core,
        effects: native,
        effectsSource: source,
        localFiles: files,
        nativeEngine: () => true,
      );
      addTearDown(r.dispose);
      unawaited(r.play(podcast, ep));
      await settle();
      channel.calls.clear();
    }

    test('trim off with boost on: new trim level, no reload, no boost '
        'change', () async {
      await playOnNative(
        const PlaybackEffects(trim: TrimLevel.medium, boost: true),
      );
      source.set(const PlaybackEffects(boost: true));
      await settle();
      expect(channel.calls, ['setTrimLevel(off)', 'setBoost(true)']);
    });

    test('boost off with trim on: boost off, trim kept, no reload', () async {
      await playOnNative(
        const PlaybackEffects(trim: TrimLevel.medium, boost: true),
      );
      source.set(const PlaybackEffects(trim: TrimLevel.medium));
      await settle();
      expect(channel.calls, ['setTrimLevel(medium)', 'setBoost(false)']);
    });
  });
}

class _LiveFake extends FakePlaybackEngine implements LiveEffectsEngine {
  _LiveFake(super.name);

  Object? applyError;
  var applyCalls = 0;

  @override
  Future<void> applyEffects() async {
    applyCalls++;
    final error = applyError;
    if (error != null) throw error;
  }
}
