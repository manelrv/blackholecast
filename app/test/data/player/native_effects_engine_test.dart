import 'dart:async';

import 'package:blackholecast/data/player/native_effects_engine.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_audio_engine_channel.dart';

/// The adapter from the native engine channel to the playback seam
/// (listen-better, E4).
void main() {
  late FakeAudioEngineChannel channel;
  late InMemoryPlaybackEffects effects;
  late NativeEffectsEngine engine;

  setUp(() {
    channel = FakeAudioEngineChannel();
    effects = InMemoryPlaybackEffects(
      const PlaybackEffects(trim: TrimLevel.light, boost: true),
    );
    engine = NativeEffectsEngine(channel: channel, effects: effects);
  });

  tearDown(() => engine.dispose());

  Future<List<T>> collect<T>(Stream<T> s, void Function() act) async {
    final out = <T>[];
    final sub = s.listen(out.add);
    act();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    return out;
  }

  test('loadFile applies trim and boost from the effects source, then '
      'loads at the start position and returns the duration', () async {
    final duration = await engine.loadFile(
      '/files/one.mp3',
      start: const Duration(seconds: 90),
    );
    expect(duration, const Duration(minutes: 10));
    expect(channel.calls, [
      'setTrimLevel(light)',
      'setBoost(true)',
      'load(/files/one.mp3, 90000)',
    ]);
  });

  test('loadFile without a start loads at zero', () async {
    await engine.loadFile('/files/one.mp3');
    expect(channel.calls.last, 'load(/files/one.mp3, 0)');
  });

  test('each load reads the effects in force then', () async {
    await engine.loadFile('/a.mp3');
    effects.set(const PlaybackEffects(trim: TrimLevel.strong));
    channel.calls.clear();
    await engine.loadFile('/a.mp3');
    expect(channel.calls, [
      'setTrimLevel(strong)',
      'setBoost(false)',
      'load(/a.mp3, 0)',
    ]);
    effects.set(PlaybackEffects.none);
    channel.calls.clear();
    await engine.loadFile('/a.mp3');
    expect(channel.calls.take(2), ['setTrimLevel(off)', 'setBoost(false)']);
  });

  test('a load that reports no duration returns null', () async {
    channel.loadDuration = null;
    expect(await engine.loadFile('/a.mp3'), isNull);
  });

  test('a failing load throws the platform error, and the engine is not '
      'left wanting to play', () async {
    channel.loadError = PlatformException(code: 'unsupported');
    await expectLater(
      engine.loadFile('/a.mp3'),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
      ),
    );
    channel.loadError = null;
    final statuses = await collect(
      engine.statuses,
      () => channel.emit(const StateEvent(EngineState.loading)),
    );
    expect(statuses.single.playing, isFalse);
  });

  test('loadUrl is refused: the effects engine plays local files only', () {
    expect(
      engine.loadUrl('https://cdn.test/a.mp3'),
      throwsA(isA<UnsupportedError>()),
    );
    expect(channel.calls, isEmpty);
  });

  test('positions, durations and trimmed time are source time', () async {
    final positions = <Duration>[];
    final durations = <Duration?>[];
    final trimmed = <Duration>[];
    final subs = [
      engine.positions.listen(positions.add),
      engine.durations.listen(durations.add),
      engine.trimmed.listen(trimmed.add),
    ];
    channel
      ..emit(const PositionEvent(Duration(milliseconds: 200)))
      ..emit(const DurationEvent(Duration(minutes: 5)))
      ..emit(const TrimmedEvent(Duration(milliseconds: 1500)))
      ..emit(const PositionEvent(Duration(milliseconds: 400)));
    await Future<void>.delayed(Duration.zero);
    for (final s in subs) {
      await s.cancel();
    }
    expect(positions, [
      const Duration(milliseconds: 200),
      const Duration(milliseconds: 400),
    ]);
    expect(durations, [const Duration(minutes: 5)]);
    expect(trimmed, [const Duration(milliseconds: 1500)]);
  });

  test('states map to statuses; playing follows the request to play', () async {
    await engine.loadFile('/a.mp3');
    final statuses = <EngineStatus>[];
    final sub = engine.statuses.listen(statuses.add);
    channel.emit(const StateEvent(EngineState.loading));
    channel.emit(const StateEvent(EngineState.ready));
    unawaited(engine.play());
    channel.emit(const StateEvent(EngineState.loading));
    channel.emit(const StateEvent(EngineState.playing));
    channel.emit(const StateEvent(EngineState.paused));
    channel.emit(const StateEvent(EngineState.playing));
    channel.emit(const StateEvent(EngineState.completed));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(statuses.map((s) => (s.playing, s.loading, s.completed)).toList(), [
      (false, true, false), // loading, not asked to play
      (false, false, false), // ready
      (true, true, false), // loading while asked to play
      (true, false, false), // playing
      (false, false, false), // paused
      (true, false, false), // playing
      (false, false, true), // completed
    ]);
  });

  test('play completes when playback stops (paused)', () async {
    var done = false;
    final f = engine.play().then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    expect(channel.calls, ['play']);
    expect(done, isFalse);
    channel.emit(const StateEvent(EngineState.playing));
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    channel.emit(const StateEvent(EngineState.paused));
    await f;
    expect(done, isTrue);
  });

  test('play completes when the source completes or fails', () async {
    final a = engine.play();
    channel.emit(const StateEvent(EngineState.completed));
    await a;
    final b = engine.play();
    channel.emit(const ErrorEvent('decode', 'bad file'));
    await b;
  });

  test('a play that the native side rejects throws', () async {
    channel.playError = PlatformException(code: 'unsupported');
    await expectLater(engine.play(), throwsA(isA<PlatformException>()));
  });

  test('pause is forwarded and drops the request to play', () async {
    unawaited(engine.play());
    await engine.pause();
    expect(channel.calls, ['play', 'pause']);
    final statuses = await collect(
      engine.statuses,
      () => channel.emit(const StateEvent(EngineState.loading)),
    );
    expect(statuses.single.playing, isFalse);
  });

  test('error events reach the errors stream with code and message', () async {
    final errors = await collect(
      engine.errors,
      () => channel.emit(const ErrorEvent('unsupported', 'no engine')),
    );
    expect(errors, hasLength(1));
    final e = errors.single as NativeEngineError;
    expect(e.code, 'unsupported');
    expect(e.message, 'no engine');
    expect(e.toString(), contains('unsupported'));
  });

  test(
    'seek and speed are forwarded; the speed holds over a new load',
    () async {
      await engine.seek(const Duration(seconds: 3));
      await engine.setSpeed(1.5);
      expect(channel.calls, ['seek(3000)', 'setSpeed(1.5)']);
      channel.calls.clear();
      await engine.loadFile('/b.mp3');
      expect(channel.calls.last, 'setSpeed(1.5)');
      expect(channel.calls.contains('load(/b.mp3, 0)'), isTrue);
    },
  );

  test(
    'the volume is forwarded, and the native mixer keeps it over loads',
    () async {
      await engine.setVolume(0.4);
      expect(channel.calls, ['setVolume(0.4)']);
      channel.calls.clear();
      await engine.loadFile('/b.mp3');
      expect(channel.calls.any((c) => c.startsWith('setVolume')), isFalse);
    },
  );

  test('speed 1 is not re-sent after a load', () async {
    await engine.loadFile('/b.mp3');
    expect(channel.calls.any((c) => c.startsWith('setSpeed')), isFalse);
  });

  test('the speed holds over every later load, not only the first', () async {
    await engine.setSpeed(2.5);
    channel.calls.clear();
    await engine.loadFile('/b.mp3');
    await engine.loadFile('/c.mp3');
    expect(channel.calls.where((c) => c == 'setSpeed(2.5)'), hasLength(2));
    expect(
      channel.calls.indexOf('setSpeed(2.5)'),
      greaterThan(channel.calls.indexOf('load(/b.mp3, 0)')),
    );
  });

  test(
    'a repeated play completes every pending future when it stops',
    () async {
      final first = engine.play();
      final second = engine.play();
      final results = <String>[];
      unawaited(first.then((_) => results.add('first')));
      unawaited(second.then((_) => results.add('second')));
      await Future<void>.delayed(Duration.zero);
      expect(results, isEmpty);
      channel.emit(const StateEvent(EngineState.paused));
      await Future.wait([first, second]);
      await Future<void>.delayed(Duration.zero);
      expect(results, unorderedEquals(['first', 'second']));
    },
  );

  test('a failed native dispose still ends the streams and the '
      'subscription, and the error reaches the caller', () async {
    channel.disposeError = PlatformException(code: 'boom');
    var ended = false;
    engine.statuses.listen(null, onDone: () => ended = true);
    final done = engine.play();
    await expectLater(engine.dispose(), throwsA(isA<PlatformException>()));
    await done;
    expect(ended, isTrue);
    expect(channel.hasListeners, isFalse);
  });

  test(
    'dispose releases the channel, ends the streams and frees play',
    () async {
      final done = engine.play();
      var ended = false;
      engine.statuses.listen(null, onDone: () => ended = true);
      await engine.dispose();
      await done;
      expect(channel.disposed, isTrue);
      expect(ended, isTrue);
      // A second dispose does nothing.
      await engine.dispose();
      expect(channel.calls.where((c) => c == 'dispose'), hasLength(1));
    },
  );
}
