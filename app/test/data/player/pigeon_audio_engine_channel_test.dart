import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';
import 'package:blackholecast_audio_engine/src/messages.g.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Host API whose dispose fails.
class _FailingHost extends AudioEngineHostApi {
  @override
  Future<void> dispose(int session, int seq) async =>
      throw PlatformException(code: 'boom');
}

/// Host API that records the numbers each command carries.
class _RecordingHost extends AudioEngineHostApi {
  final numbers = <(String, int, int)>[];

  @override
  Future<int?> load(int session, int seq, String localPath, int startMs) async {
    numbers.add(('load', session, seq));
    return null;
  }

  @override
  Future<void> play(int session, int seq) async =>
      numbers.add(('play', session, seq));

  @override
  Future<void> pause(int session, int seq) async =>
      numbers.add(('pause', session, seq));

  @override
  Future<void> seek(int session, int seq, int positionMs) async =>
      numbers.add(('seek', session, seq));

  @override
  Future<void> setSpeed(int session, int seq, double speed) async =>
      numbers.add(('setSpeed', session, seq));

  @override
  Future<void> setTrimLevel(
    int session,
    int seq,
    EngineTrimLevel level,
  ) async => numbers.add(('setTrimLevel', session, seq));

  @override
  Future<void> setBoost(int session, int seq, bool enabled) async =>
      numbers.add(('setBoost', session, seq));

  @override
  Future<void> setVolume(int session, int seq, double volume) async =>
      numbers.add(('setVolume', session, seq));

  @override
  Future<void> dispose(int session, int seq) async =>
      numbers.add(('dispose', session, seq));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a failed native dispose still closes the event stream and frees the '
      'event handler, and the error reaches the caller', () async {
    final channel = PigeonAudioEngineChannel(host: _FailingHost());
    var ended = false;
    channel.events.listen(null, onDone: () => ended = true);
    await expectLater(
      channel.dispose(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'boom')),
    );
    await Future<void>.delayed(Duration.zero);
    expect(ended, isTrue);
    // The handler is gone: a new channel can register its own.
    final again = PigeonAudioEngineChannel(host: _FailingHost());
    addTearDown(() => again.dispose().catchError((_) {}));
  });

  test(
    'every command is numbered at the call, in call order, per session',
    () async {
      final host = _RecordingHost();
      final channel = PigeonAudioEngineChannel(host: host);
      // Not awaited between calls: the numbers are taken synchronously.
      final calls = [
        channel.load('/a.mp3', Duration.zero),
        channel.play(),
        channel.pause(),
        channel.seek(const Duration(seconds: 1)),
        channel.setSpeed(1.5),
        channel.setTrimLevel(EngineTrimLevel.light),
        channel.setBoost(true),
        channel.setVolume(0.5),
      ];
      await Future.wait(calls);
      await channel.dispose();
      expect(host.numbers.map((n) => n.$1), [
        'load',
        'play',
        'pause',
        'seek',
        'setSpeed',
        'setTrimLevel',
        'setBoost',
        'setVolume',
        'dispose',
      ]);
      expect(host.numbers.map((n) => n.$3), [0, 1, 2, 3, 4, 5, 6, 7, 8]);
      final session = host.numbers.first.$2;
      expect(host.numbers.every((n) => n.$2 == session), isTrue);

      final next = _RecordingHost();
      final later = PigeonAudioEngineChannel(host: next);
      await later.play();
      await later.dispose();
      expect(next.numbers.first.$2, greaterThan(session));
      expect(next.numbers.first.$3, 0);
    },
  );
}
