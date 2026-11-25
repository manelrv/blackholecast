import 'package:blackholecast_audio_engine/blackholecast_audio_engine.dart';
import 'package:blackholecast_audio_engine/src/messages.g.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Host API whose dispose fails.
class _FailingHost extends AudioEngineHostApi {
  @override
  Future<void> dispose() async => throw PlatformException(code: 'boom');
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
}
