import 'package:blackholecast/data/shortcuts/intents_shortcut_source.dart';
import 'package:blackholecast/domain/shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('blackholecast/shortcuts');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> pending;
  late int takeCalls;

  setUp(() {
    pending = [];
    takeCalls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      if (call.method == 'takePending') {
        takeCalls++;
        final out = List<String>.of(pending);
        pending.clear();
        return out;
      }
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> nativeRun(Object? id) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('run', id)),
      (_) {},
    );
  }

  test('a run call dispatches the matching action, one per id', () async {
    final got = <ShortcutAction>[];
    MethodChannelIntentsShortcutSource().listen(got.add);
    for (final action in ShortcutAction.values) {
      await nativeRun(action.id);
    }
    expect(got, ShortcutAction.values);
  });

  test('an unknown or malformed id is ignored', () async {
    final got = <ShortcutAction>[];
    MethodChannelIntentsShortcutSource().listen(got.add);
    await nativeRun('bogus');
    await nativeRun(null);
    await nativeRun(42);
    expect(got, isEmpty);
  });

  test('ids pending from a cold start run once, in order', () async {
    pending = ['up_next', 'nope', 'search'];
    final got = <ShortcutAction>[];
    MethodChannelIntentsShortcutSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect(got, [ShortcutAction.upNext, ShortcutAction.search]);
    expect(takeCalls, 1);
    await nativeRun('resume');
    expect(got.last, ShortcutAction.resume);
    expect(got, hasLength(3));
  });

  test('a missing native side (no plugin) is harmless', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    final got = <ShortcutAction>[];
    MethodChannelIntentsShortcutSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect(got, isEmpty);
  });
}
