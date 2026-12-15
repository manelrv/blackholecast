import 'package:blackholecast/data/transcription/platform_low_battery_status.dart';
import 'package:blackholecast/domain/low_battery.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// S1 of D50: what "low battery" means, read from the
/// `blackholecast/battery` event channel of the macOS Runner.
const _channel = EventChannel('blackholecast/battery');

Map<String, Object?> reading({
  Object? percent = 50,
  bool charging = false,
  bool lowPowerMode = false,
}) => {'percent': percent, 'charging': charging, 'lowPowerMode': lowPowerMode};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MockStreamHandlerEventSink? sink;

  setUp(() {
    sink = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          _channel,
          MockStreamHandler.inline(
            onListen: (arguments, events) => sink = events,
            onCancel: (arguments) => sink = null,
          ),
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(_channel, null);
  });

  /// The values the status reports while [readings] arrive.
  Future<List<bool>> lowFor(List<Map<String, Object?>> readings) async {
    final status = ChannelLowBatteryStatus();
    final seen = <bool>[];
    final sub = status.watch().listen(seen.add);
    await Future<void>.delayed(Duration.zero);
    for (final r in readings) {
      sink!.success(r);
      await Future<void>.delayed(Duration.zero);
    }
    await sub.cancel();
    return seen;
  }

  test('19 % is low, 20 % is not (not charging)', () async {
    expect(await lowFor([reading(percent: 19), reading(percent: 20)]), [
      true,
      false,
    ]);
  });

  test('charging at a low level is not low', () async {
    expect(await lowFor([reading(percent: 5, charging: true)]), [false]);
    expect(await lowFor([reading(percent: 5)]), [true]);
  });

  test('Low Power Mode alone is low, whatever the level', () async {
    expect(await lowFor([reading(percent: 80, lowPowerMode: true)]), [true]);
    expect(
      await lowFor([reading(percent: 80, charging: true, lowPowerMode: true)]),
      [true],
    );
  });

  test('a Mac without a battery is never low, unless Low Power Mode', () async {
    expect(await lowFor([reading(percent: null)]), [false]);
    expect(await lowFor([reading(percent: null, lowPowerMode: true)]), [true]);
  });

  test('only changes are reported', () async {
    expect(
      await lowFor([
        reading(percent: 50),
        reading(percent: 40),
        reading(percent: 10),
        reading(percent: 9),
        reading(percent: 30),
      ]),
      [false, true, false],
    );
  });

  test('a channel error is never low', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          _channel,
          MockStreamHandler.inline(
            onListen: (arguments, events) => events.error(code: 'no-reader'),
          ),
        );
    expect(await ChannelLowBatteryStatus().watch().first, isFalse);
  });

  test('isLowBattery states the rule on its own', () {
    expect(isLowBattery(percent: 19, charging: false), isTrue);
    expect(isLowBattery(percent: 20, charging: false), isFalse);
    expect(isLowBattery(percent: 19, charging: true), isFalse);
    expect(isLowBattery(percent: null, charging: false), isFalse);
    expect(
      isLowBattery(percent: 90, charging: true, lowPowerMode: true),
      isTrue,
    );
  });

  test('NeverLowBattery (Linux, Windows) reports not low and ends', () async {
    expect(await const NeverLowBattery().watch().toList(), [false]);
  });
}
