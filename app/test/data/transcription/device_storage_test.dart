import 'dart:io';

import 'package:blackholecast/data/transcription/device_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('blackholecast/storage');
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(Object? Function(MethodCall) handler) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('iOS and Android ask the platform for free space', () async {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      calls.clear();
      answer((_) => 123456);
      final storage = PlatformDeviceStorage(platform: platform);
      expect(await storage.freeSpace('/data/x'), 123456);
      expect(calls.single.method, 'freeSpace');
      expect(calls.single.arguments, '/data/x');
    }
  });

  test('a platform without the plugin answers unknown', () async {
    final storage = PlatformDeviceStorage(platform: TargetPlatform.iOS);
    expect(await storage.freeSpace('/x'), isNull);
    await storage.excludeFromBackup('/x'); // must not throw
  });

  test('exclusion from backup is asked on iOS only', () async {
    answer((_) => null);
    await PlatformDeviceStorage(platform: TargetPlatform.iOS)
        .excludeFromBackup('/data/m');
    expect(calls.single.method, 'excludeFromBackup');
    expect(calls.single.arguments, '/data/m');
    calls.clear();
    await PlatformDeviceStorage(platform: TargetPlatform.android)
        .excludeFromBackup('/data/m');
    await PlatformDeviceStorage(platform: TargetPlatform.macOS)
        .excludeFromBackup('/data/m');
    expect(calls, isEmpty);
  });

  test('macOS reads the available column of df', () async {
    final storage = PlatformDeviceStorage(
      platform: TargetPlatform.macOS,
      run: (exe, args) async {
        expect(exe, 'df');
        expect(args, ['-k', '/data/x']);
        return ProcessResult(
          1,
          0,
          'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
              '/dev/disk3s5 971350180 400000000 500000 45% /System/Volumes/Data\n',
          '',
        );
      },
    );
    expect(await storage.freeSpace('/data/x'), 500000 * 1024);
  });

  test('df output that cannot be read is unknown', () async {
    final storage = PlatformDeviceStorage(
      platform: TargetPlatform.linux,
      run: (_, _) async => ProcessResult(1, 1, '', 'boom'),
    );
    expect(await storage.freeSpace('/x'), isNull);
  });

  test('Windows has no answer', () async {
    expect(
      await PlatformDeviceStorage(platform: TargetPlatform.windows)
          .freeSpace('/x'),
      isNull,
    );
  });
}
