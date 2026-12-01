import 'package:blackholecast/data/transcription/device_log.dart';
import 'package:blackholecast/data/transcription/lifecycle_foreground.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// S3: which lifecycle states count as the foreground, and the iOS release
/// log path.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('LifecycleForeground', () {
    late LifecycleForeground foreground;
    late List<bool> changes;

    setUp(() {
      foreground = LifecycleForeground(initial: AppLifecycleState.resumed);
      changes = [];
      foreground.changes.listen(changes.add);
    });

    tearDown(() => foreground.dispose());

    Future<void> go(AppLifecycleState state) async {
      binding.handleAppLifecycleStateChanged(state);
      await Future<void>.delayed(Duration.zero);
    }

    test(
      'inactive alone is still the foreground (Control Center pull)',
      () async {
        await go(AppLifecycleState.inactive);
        expect(foreground.isForeground, isTrue);
        expect(changes, isEmpty);
      },
    );

    test('hidden and paused are the background; resumed comes back', () async {
      await go(AppLifecycleState.inactive);
      await go(AppLifecycleState.hidden);
      expect(foreground.isForeground, isFalse);
      await go(AppLifecycleState.paused);
      expect(foreground.isForeground, isFalse);
      await go(AppLifecycleState.hidden);
      await go(AppLifecycleState.inactive);
      expect(foreground.isForeground, isTrue);
      expect(changes, [false, true]);
    });

    test('a null state counts as the foreground', () {
      final f = LifecycleForeground(initial: null);
      addTearDown(f.dispose);
      // Reads the binding's state: resumed or null in tests.
      expect(f.isForeground, isTrue);
    });
  });

  group('deviceLog', () {
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('blackholecast/log'),
        (call) async {
          calls.add(call);
          return null;
        },
      );
    });

    tearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('blackholecast/log'),
        null,
      ),
    );

    test('iOS release: the line goes to the log channel', () async {
      deviceLog(
        'BHC-transcription: x',
        platform: TargetPlatform.iOS,
        release: true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((c) => (c.method, c.arguments)), [
        ('log', 'BHC-transcription: x'),
      ]);
    });

    test('debug builds and other platforms use only debugPrint', () async {
      deviceLog('a', platform: TargetPlatform.iOS, release: false);
      deviceLog('b', platform: TargetPlatform.android, release: true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);
    });

    test('a failing channel never throws', () async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('blackholecast/log'),
        (call) async => throw PlatformException(code: 'x'),
      );
      deviceLog('a', platform: TargetPlatform.iOS, release: true);
      await Future<void>.delayed(Duration.zero);
    });
  });
}
