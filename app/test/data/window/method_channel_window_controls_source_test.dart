import 'package:blackholecast/data/window/method_channel_window_controls_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('blackholecast/window_controls');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void mockGet(Object? Function() value) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      return call.method == 'get' ? value() : null;
    });
  }

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> nativePush(Object? value) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('inset', value)),
      (_) {},
    );
  }

  test('current asks the native side with get', () async {
    mockGet(() => 24.0);
    expect(await MethodChannelWindowControlsSource().current(), 24);
  });

  test('current is 0 for an integer, null or unreadable answer', () async {
    final source = MethodChannelWindowControlsSource();
    mockGet(() => 18);
    expect(await source.current(), 18);
    mockGet(() => null);
    expect(await source.current(), 0);
    mockGet(() => 'x');
    expect(await source.current(), 0);
    mockGet(() => -5.0);
    expect(await source.current(), 0);
  });

  test('current is 0 without a native side', () async {
    expect(await MethodChannelWindowControlsSource().current(), 0);
  });

  test('listen delivers the pushed values and ignores bad ones', () async {
    final seen = <double>[];
    MethodChannelWindowControlsSource().listen(seen.add);
    await nativePush(24.0);
    await nativePush(0);
    await nativePush('x');
    await nativePush(null);
    await nativePush(-3.0);
    expect(seen, [24.0, 0.0]);
  });
}
