import 'dart:async';

import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/native_effects_engine.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/data/player/session_activation.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:flutter/services.dart';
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
      expect(statuses.where((s) => s.playing), isEmpty);
      await sub.cancel();
    });

    test('a pause before a play does not cancel it', () async {
      final engine = engine0();
      await engine.pause();
      await engine.play();
      expect(audio.playCalls, 1);
    });

    test(
      'a refused activation during a pending resume plays nothing',
      () async {
        final gate = Completer<bool>();
        var deferActivation = false;
        final engine = JustAudioEngine(
          audio: audio,
          activateSession: () =>
              deferActivation ? gate.future : Future.value(true),
        );
        final player = JustAudioEpisodePlayer(audio: audio, engine: engine);
        addTearDown(player.dispose);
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

        // A call is active: the system refuses the activation.
        deferActivation = true;
        await player.resume();
        gate.complete(false);
        await pumpEventQueue();
        expect(audio.playCalls, 1, reason: 'only the first play');
        expect(player.state.playing, isFalse);
      },
    );

    test('resume cannot report playing and naturally completed', () async {
      audio.dataOnLoad = true;
      final engine = engine0();
      final player = JustAudioEpisodePlayer(audio: audio, engine: engine);
      addTearDown(player.dispose);
      final loading = player.play(podcast, episode('A'));
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(const Duration(hours: 1));
      await loading;
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.positionCtl.add(const Duration(minutes: 59));
      await pumpEventQueue();
      audio.stateCtl.add(PlayerState(true, ProcessingState.completed));
      await pumpEventQueue();
      expect(player.state.completed, isTrue);
      await player.resume();
      await pumpEventQueue();
      expect(
        player.state.completed && player.state.playing,
        isFalse,
        reason: 'a completed episode is never also playing',
      );
    });

    for (final (how, finish) in <(String, void Function(Completer<bool>))>[
      ('refused', (g) => g.complete(false)),
      (
        'throwing',
        (g) => g.completeError(PlatformException(code: '560557684')),
      ),
    ]) {
      test('a stale $how activation has no effect on a newer play', () async {
        final gates = <Completer<bool>>[];
        final engine = JustAudioEngine(
          audio: audio,
          activateSession: () {
            final g = Completer<bool>();
            gates.add(g);
            return g.future;
          },
        );
        addTearDown(engine.dispose);
        final statuses = <EngineStatus>[];
        final sub = engine.statuses.listen(statuses.add);
        final a = engine.play();
        await engine.pause();
        final b = engine.play();
        gates[1].complete(true);
        await b;
        expect(audio.playCalls, 1);
        final pauses = audio.pauseCalls;
        final seen = statuses.length;
        // A's late answer, refused or not, changes nothing.
        finish(gates[0]);
        await a;
        await pumpEventQueue();
        expect(audio.playCalls, 1);
        expect(audio.pauseCalls, pauses);
        expect(statuses.length, seen);
        await sub.cancel();
      });
    }

    for (final (name, halt)
        in <(String, Future<void> Function(JustAudioEngine))>[
          ('stop', (e) => e.stop()),
          ('a URL load', (e) => e.loadUrl('https://x.test/a.mp3')),
          ('a file load', (e) => e.loadFile('/a.mp3')),
          ('a live load', (e) => e.loadLive('https://x.test/live')),
          ('dispose', (e) => e.dispose()),
        ]) {
      test('$name during the activation cancels that play', () async {
        final gate = Completer<bool>();
        final engine = JustAudioEngine(
          audio: audio,
          activateSession: () => gate.future,
        );
        final start = engine.play();
        unawaited(halt(engine));
        gate.complete(true);
        await start;
        await pumpEventQueue();
        expect(audio.playCalls, 0);
      });
    }

    test(
      'a throwing activation of the current attempt ends not playing',
      () async {
        final engine = JustAudioEngine(
          audio: audio,
          activateSession: () async =>
              throw PlatformException(code: '560557684'),
        );
        final player = JustAudioEpisodePlayer(audio: audio, engine: engine);
        addTearDown(player.dispose);
        final loading = player.play(podcast, episode('A'));
        await pumpEventQueue();
        audio.setUrlCompleters.single.complete(const Duration(hours: 1));
        await loading;
        await pumpEventQueue();
        expect(audio.playCalls, 0);
        expect(player.state.playing, isFalse);
      },
    );

    test('a halt during refusal cleanup silences the old throw', () async {
      final held = _HeldRefusalPause();
      final gates = <Completer<bool>>[];
      final engine = JustAudioEngine(
        audio: held,
        activateSession: () {
          final g = Completer<bool>();
          gates.add(g);
          return g.future;
        },
      );
      addTearDown(engine.dispose);
      final statuses = <EngineStatus>[];
      final sub = engine.statuses.listen(statuses.add);
      Object? failure;
      final a = engine.play().then<void>(
        (_) {},
        onError: (Object e) {
          failure = e;
        },
      );
      held.holdNext = true;
      gates[0].completeError(PlatformException(code: '560557684'));
      await pumpEventQueue();
      // A is cleaning up its refusal; the user pauses and plays again.
      await engine.pause();
      final b = engine.play();
      gates[1].complete(true);
      await b;
      expect(held.playCalls, 1);
      held.gate.complete();
      await a;
      await pumpEventQueue();
      expect(failure, isNull, reason: 'the old attempt must not fail B');
      expect(statuses.where((s) => !s.playing), isEmpty);
      await sub.cancel();
    });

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
    test('a halt during refusal cleanup silences the old throw', () async {
      final channel = _HeldNativeRefusalPause();
      var activations = 0;
      final engine = NativeEffectsEngine(
        channel: channel,
        effects: InMemoryPlaybackEffects(),
        activateSession: () async {
          if (++activations == 2) throw PlatformException(code: '560557684');
          return true;
        },
      );
      addTearDown(engine.dispose);
      await engine.loadFile('/a.mp3');
      unawaited(engine.play());
      await pumpEventQueue();

      channel.calls.clear();
      final refusal = engine.play().then<Object?>(
        (_) => null,
        onError: (Object error) => error,
      );
      await pumpEventQueue();
      expect(channel.calls, ['pause']);

      await engine.pause();
      unawaited(engine.play());
      await pumpEventQueue();
      expect(channel.calls, ['pause', 'pause', 'play']);

      channel.reply.complete();
      expect(await refusal, isNull);
    });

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
      expect(statuses.where((s) => s.playing), isEmpty);
      await sub.cancel();
    });

    for (final (how, finish) in <(String, void Function(Completer<bool>))>[
      ('refused', (g) => g.complete(false)),
      (
        'throwing',
        (g) => g.completeError(PlatformException(code: '560557684')),
      ),
    ]) {
      test('a stale $how activation has no effect on a newer play', () async {
        final gates = <Completer<bool>>[];
        final channel = FakeAudioEngineChannel();
        final engine = NativeEffectsEngine(
          channel: channel,
          effects: InMemoryPlaybackEffects(),
          activateSession: () {
            final g = Completer<bool>();
            gates.add(g);
            return g.future;
          },
        );
        addTearDown(engine.dispose);
        await engine.loadFile('/a.mp3');
        channel.calls.clear();
        final statuses = <EngineStatus>[];
        final sub = engine.statuses.listen(statuses.add);
        final a = engine.play();
        await engine.pause();
        unawaited(engine.play());
        gates[1].complete(true);
        await pumpEventQueue();
        expect(channel.calls, ['pause', 'play']);
        final seen = statuses.length;
        finish(gates[0]);
        await a;
        await pumpEventQueue();
        expect(channel.calls, ['pause', 'play']);
        expect(statuses.length, seen);
        await sub.cancel();
      });
    }

    for (final (name, halt)
        in <(String, Future<void> Function(NativeEffectsEngine))>[
          ('stop', (e) => e.stop()),
          ('a load', (e) => e.loadFile('/b.mp3')),
          ('dispose', (e) => e.dispose()),
        ]) {
      test('$name during the activation cancels that play', () async {
        final gate = Completer<bool>();
        final channel = FakeAudioEngineChannel();
        final engine = NativeEffectsEngine(
          channel: channel,
          effects: InMemoryPlaybackEffects(),
          activateSession: () => gate.future,
        );
        addTearDown(engine.dispose);
        await engine.loadFile('/a.mp3');
        final start = engine.play();
        await halt(engine);
        channel.calls.clear();
        gate.complete(true);
        await start;
        await pumpEventQueue();
        expect(channel.calls, isNot(contains('play')));
      });
    }

    test(
      'a throwing activation of the current attempt does not play',
      () async {
        final channel = FakeAudioEngineChannel();
        final engine = NativeEffectsEngine(
          channel: channel,
          effects: InMemoryPlaybackEffects(),
          activateSession: () async =>
              throw PlatformException(code: '560557684'),
        );
        addTearDown(engine.dispose);
        await engine.loadFile('/a.mp3');
        channel.calls.clear();
        final statuses = <EngineStatus>[];
        final sub = engine.statuses.listen(statuses.add);
        await expectLater(engine.play(), throwsA(isA<PlatformException>()));
        await pumpEventQueue();
        expect(channel.calls, isNot(contains('play')));
        expect(statuses.map((s) => s.playing), [false]);
        await sub.cancel();
      },
    );

    test('a throwing repeat activation settles the prior play', () async {
      var fail = false;
      final channel = FakeAudioEngineChannel();
      final engine = NativeEffectsEngine(
        channel: channel,
        effects: InMemoryPlaybackEffects(),
        activateSession: () async {
          if (fail) throw PlatformException(code: '560557684');
          return true;
        },
      );
      addTearDown(engine.dispose);
      await engine.loadFile('/a.mp3');
      var priorDone = false;
      unawaited(engine.play().then((_) => priorDone = true));
      await pumpEventQueue();
      expect(priorDone, isFalse);
      channel.calls.clear();
      fail = true;
      await expectLater(engine.play(), throwsA(isA<PlatformException>()));
      await pumpEventQueue();
      expect(priorDone, isTrue, reason: 'the earlier play ends');
      expect(channel.calls, ['pause']);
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

/// Its next pause waits for [gate] once [holdNext] is set.
class _HeldNativeRefusalPause extends FakeAudioEngineChannel {
  final reply = Completer<void>();
  var _pauseCount = 0;

  @override
  Future<void> pause() async {
    final hold = ++_pauseCount == 1;
    await super.pause();
    if (hold) await reply.future;
  }
}

class _HeldRefusalPause extends ControlledAudio {
  final gate = Completer<void>();
  var holdNext = false;

  @override
  Future<void> pause() async {
    final hold = holdNext;
    holdNext = false;
    await super.pause();
    if (hold) await gate.future;
  }
}
