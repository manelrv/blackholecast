import 'dart:async';

import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/native_effects_engine.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/data/player/session_activation.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_audio_engine_channel.dart';
import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

/// I30 iPhone: the audio session is activated before every play reaches an
/// engine, so a session iOS deactivated cannot leave Play silent.
void main() {
  group('the standard engine', () {
    late ControlledAudio audio;
    late List<String> log;
    var activation = true;

    JustAudioEngine engine0({bool withActivation = true}) => JustAudioEngine(
      audio: audio,
      activateSession: withActivation
          ? () async {
              log.add('activate(plays so far: ${audio.playCalls})');
              return activation;
            }
          : null,
    );

    setUp(() {
      audio = ControlledAudio();
      log = [];
      activation = true;
    });

    test('activates the session, then plays', () async {
      final engine = engine0();
      await engine.play();
      expect(log, ['activate(plays so far: 0)']);
      expect(audio.playCalls, 1);
    });

    test('every play activates again, also one just_audio would '
        'swallow as already playing', () async {
      final engine = engine0();
      await engine.play();
      await engine.play();
      expect(log, hasLength(2));
      expect(audio.playCalls, 2);
    });

    test(
      'a refused activation plays nothing and reports not playing',
      () async {
        activation = false;
        final engine = engine0();
        final statuses = <EngineStatus>[];
        final sub = engine.statuses.listen(statuses.add);
        await engine.play();
        await pumpEventQueue();
        expect(audio.playCalls, 0);
        expect(audio.pauseCalls, 1);
        expect(statuses.map((s) => s.playing), [false]);
        await sub.cancel();
      },
    );

    test(
      'without an activation (Android, Windows, Linux) it just plays',
      () async {
        final engine = engine0(withActivation: false);
        await engine.play();
        expect(log, isEmpty);
        expect(audio.playCalls, 1);
      },
    );

    group('through the player', () {
      late JustAudioEpisodePlayer player;
      final ep = episode('A');

      Future<void> start() async {
        final loading = player.play(podcast, ep);
        await pumpEventQueue();
        audio.setUrlCompleters.single.complete(const Duration(minutes: 10));
        await loading;
        await pumpEventQueue();
      }

      setUp(() {
        player = JustAudioEpisodePlayer(audio: audio, engine: engine0());
        addTearDown(player.dispose);
      });

      test('play and resume activate before the engine plays', () async {
        await start();
        expect(log, ['activate(plays so far: 0)']);
        expect(audio.playCalls, 1);
        await player.pause();
        await player.resume();
        await pumpEventQueue();
        expect(log.last, 'activate(plays so far: 1)');
        expect(log, hasLength(2));
        expect(audio.playCalls, 2);
      });

      test('a refused activation leaves the player paused', () async {
        activation = false;
        await start();
        expect(audio.playCalls, 0);
        expect(player.state.playing, isFalse);
      });
    });
  });

  group('the effects engine', () {
    test('activates the session before the channel plays', () async {
      final channel = FakeAudioEngineChannel();
      final engine = NativeEffectsEngine(
        channel: channel,
        effects: InMemoryPlaybackEffects(),
        activateSession: () async {
          channel.calls.add('activate');
          return true;
        },
      );
      addTearDown(engine.dispose);
      await engine.loadFile('/a.mp3');
      channel.calls.clear();
      unawaited(engine.play());
      await pumpEventQueue();
      expect(channel.calls, ['activate', 'play']);
    });

    test('a refused activation does not play and the play ends', () async {
      final channel = FakeAudioEngineChannel();
      final engine = NativeEffectsEngine(
        channel: channel,
        effects: InMemoryPlaybackEffects(),
        activateSession: () async => false,
      );
      addTearDown(engine.dispose);
      await engine.loadFile('/a.mp3');
      channel.calls.clear();
      final statuses = <EngineStatus>[];
      final sub = engine.statuses.listen(statuses.add);
      await engine.play();
      await pumpEventQueue();
      expect(channel.calls, isNot(contains('play')));
      expect(statuses.map((s) => s.playing), [false]);
      await sub.cancel();
    });
  });

  group('sessionActivation', () {
    var activations = 0;
    Future<bool> activate() async {
      activations++;
      return true;
    }

    setUp(() => activations = 0);

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      test('is the session activation on $platform', () async {
        final fn = sessionActivation(platform, activate);
        expect(fn, isNotNull);
        expect(await fn!(), isTrue);
        expect(activations, 1);
      });
    }

    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      test('is none on $platform (just_audio asks for focus there)', () {
        expect(sessionActivation(platform, activate), isNull);
      });
    }
  });
}
