import 'package:blackholecast/state/auto_transcription.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('blackholecast/login_item');
  final calls = <MethodCall>[];

  void handle(Future<Object?> Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return handler == null ? Future.value(null) : handler(call);
        });
  }

  setUp(calls.clear);
  tearDown(() => handle(null));

  test('asks the system whether it supports the login item', () async {
    handle((call) async => true);
    expect(await ChannelOpenAtLoginService().isSupported(), isTrue);
    expect(calls.single.method, 'isSupported');
  });

  test('unsupported (macOS 12) is false', () async {
    handle((call) async => false);
    expect(await ChannelOpenAtLoginService().isSupported(), isFalse);
  });

  test('a platform without the channel is unsupported, not an error', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    expect(await ChannelOpenAtLoginService().isSupported(), isFalse);
  });

  test('reads the state back from the system', () async {
    handle((call) async => true);
    expect(await ChannelOpenAtLoginService().isEnabled(), isTrue);
    expect(calls.single.method, 'isEnabled');
  });

  test('setEnabled sends the flag and returns what the system says', () async {
    // The system leaves it off (needs approval in System Settings).
    handle((call) async => false);
    expect(await ChannelOpenAtLoginService().setEnabled(true), isFalse);
    expect(calls.single.method, 'setEnabled');
    expect(calls.single.arguments, true);
  });

  test('a refusal is thrown to the caller', () async {
    handle((call) => throw PlatformException(code: 'register-failed'));
    await expectLater(
      ChannelOpenAtLoginService().setEnabled(true),
      throwsA(isA<PlatformException>()),
    );
  });
}
