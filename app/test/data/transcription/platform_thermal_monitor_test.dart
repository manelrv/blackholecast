import 'package:blackholecast/data/transcription/platform_thermal_monitor.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// T4 (S9): the thermal reading over the `blackholecast/thermal` channel.
const _channel = MethodChannel('blackholecast/thermal');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  Object? Function(MethodCall call) answer = (_) => 0;

  setUp(() {
    calls = [];
    answer = (_) => 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return answer(call);
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  PlatformThermalMonitor monitor(
    TargetPlatform platform, {
    Duration poll = const Duration(milliseconds: 10),
  }) => PlatformThermalMonitor(platform: platform, pollInterval: poll);

  test('maps the native 0..3 to nominal, fair, serious, critical', () async {
    final m = monitor(TargetPlatform.iOS);
    final seen = <ThermalLevel>[];
    for (final native in [0, 1, 2, 3]) {
      answer = (_) => native;
      seen.add(await m.current());
    }
    expect(seen, [
      ThermalLevel.nominal,
      ThermalLevel.fair,
      ThermalLevel.serious,
      ThermalLevel.critical,
    ]);
    expect(calls.map((c) => c.method).toSet(), {'thermalState'});
  });

  test('anything else, an error and a missing plugin are unknown', () async {
    final m = monitor(TargetPlatform.android);
    answer = (_) => -1;
    expect(await m.current(), ThermalLevel.unknown);
    answer = (_) => 9;
    expect(await m.current(), ThermalLevel.unknown);
    answer = (_) => null;
    expect(await m.current(), ThermalLevel.unknown);
    answer = (_) => throw PlatformException(code: 'x');
    expect(await m.current(), ThermalLevel.unknown);
    answer = (_) => throw MissingPluginException();
    expect(await m.current(), ThermalLevel.unknown);
  });

  test('Linux and Windows are unknown and never ask the channel', () async {
    for (final p in [TargetPlatform.linux, TargetPlatform.windows]) {
      expect(await monitor(p).current(), ThermalLevel.unknown);
    }
    expect(calls, isEmpty);
  });

  test('watch polls while listened to and stops when cancelled', () async {
    final m = monitor(TargetPlatform.macOS);
    var level = 1;
    answer = (_) => level;
    final seen = <ThermalLevel>[];
    final sub = m.watch().listen(seen.add);
    await Future<void>.delayed(const Duration(milliseconds: 35));
    level = 2;
    await Future<void>.delayed(const Duration(milliseconds: 35));
    await sub.cancel();
    expect(seen.first, ThermalLevel.fair);
    expect(seen.last, ThermalLevel.serious);
    final after = calls.length;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(calls.length, after);
  });

  test('watch only emits a change plus a heartbeat of the same level is '
      'harmless: every tick is an event', () async {
    final m = monitor(TargetPlatform.iOS);
    final seen = <ThermalLevel>[];
    final sub = m.watch().listen(seen.add);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();
    expect(seen.length, greaterThan(1));
    expect(seen.toSet(), {ThermalLevel.nominal});
  });
}
