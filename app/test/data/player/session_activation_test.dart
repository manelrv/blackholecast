import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:blackholecast/data/player/audio_session_controller.dart';
import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/native_effects_engine.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/data/player/session_activation.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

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

    test('a pause during the activation cancels that play', () async {
      final gate = Completer<bool>();
      final engine = JustAudioEngine(
        audio: audio,
        activateSession: () => gate.future,
      );
      addTearDown(engine.dispose);
      final statuses = <EngineStatus>[];
      final sub = engine.statuses.listen(statuses.add);
      final start = engine.play();
      expect(audio.playCalls, 0);
      await engine.pause();
      gate.complete(true);
      await start;
      await pumpEventQueue();
      expect(audio.playCalls, 0);
      expect(statuses.last.playing, isFalse);
      await sub.cancel();
    });

    test('a pause before a play does not cancel it', () async {
      final engine = engine0();
      await engine.pause();
      await engine.play();
      expect(audio.playCalls, 1);
    });

    test(
      'an interruption while a resume waits for the session pauses it',
      () async {
        final gate = Completer<bool>();
        var deferActivation = false;
        var activations = 0;
        final engine = JustAudioEngine(
          audio: audio,
          activateSession: () {
            activations++;
            return deferActivation ? gate.future : Future.value(true);
          },
        );
        final player = JustAudioEpisodePlayer(audio: audio, engine: engine);
        final interruptions = StreamController<AudioInterruptionEvent>();
        final controller = AudioSessionController(
          player,
          interruptions: interruptions.stream,
          becomingNoisy: const Stream.empty(),
        );
        addTearDown(() async {
          await controller.dispose();
          await interruptions.close();
          await player.dispose();
        });
        final loading = player.play(podcast, episode('A'));
        await pumpEventQueue();
        audio.setUrlCompleters.single.complete(const Duration(hours: 1));
        await loading;
        await pumpEventQueue();
        audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
        await pumpEventQueue();
        await player.pause();
        audio.stateCtl.add(PlayerState(false, ProcessingState.ready));
        await pumpEventQueue();
        expect(player.state.playing, isFalse);

        deferActivation = true;
        await player.resume();
        expect(activations, 2);
        interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        gate.complete(true);
        await pumpEventQueue();
        expect(audio.playCalls, 1, reason: 'only the first play');
        expect(player.state.playing, isFalse);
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

    test('a pause during the activation cancels that play', () async {
      final gate = Completer<bool>();
      final channel = FakeAudioEngineChannel();
      final engine = NativeEffectsEngine(
        channel: channel,
        effects: InMemoryPlaybackEffects(),
        activateSession: () => gate.future,
      );
      addTearDown(engine.dispose);
      await engine.loadFile('/a.mp3');
      channel.calls.clear();
      final statuses = <EngineStatus>[];
      final sub = engine.statuses.listen(statuses.add);
      final start = engine.play();
      await engine.pause();
      gate.complete(true);
      await start;
      await pumpEventQueue();
      expect(channel.calls, ['pause']);
      expect(statuses.last.playing, isFalse);
      await sub.cancel();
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

    test('is the session activation on iOS', () async {
      final fn = sessionActivation(TargetPlatform.iOS, activate);
      expect(fn, isNotNull);
      expect(await fn!(), isTrue);
      expect(activations, 1);
    });

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      test(
        'is none on $platform (as before: just_audio or nothing handles it)',
        () {
          expect(sessionActivation(platform, activate), isNull);
        },
      );
    }
  });
}
