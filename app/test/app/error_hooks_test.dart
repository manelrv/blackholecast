import 'package:blackholecast/app/error_hooks.dart';
import 'package:blackholecast/domain/recent_errors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_recent_error_store.dart';

void main() {
  late FlutterExceptionHandler? savedFlutter;
  late DebugPrintCallback savedPrint;
  late bool Function(Object, StackTrace)? savedPlatform;
  late List<String> log;
  late List<FlutterErrorDetails> presented;

  setUp(() {
    savedFlutter = FlutterError.onError;
    savedPlatform = PlatformDispatcher.instance.onError;
    savedPrint = debugPrint;
    log = [];
    presented = [];
    debugPrint = (message, {wrapWidth}) => log.add(message ?? '');
    FlutterError.onError = presented.add;
    PlatformDispatcher.instance.onError = null;
  });
  tearDown(() {
    FlutterError.onError = savedFlutter;
    PlatformDispatcher.instance.onError = savedPlatform;
    debugPrint = savedPrint;
  });

  test('a framework error is recorded by type, printed with its message and '
      'still reaches the previous handler', () async {
    final store = FakeRecentErrorStore();
    installErrorHooks(store: store);
    final details = FlutterErrorDetails(
      exception: const FormatException('bad http://x.test/feed\nsecond line'),
    );
    FlutterError.onError!(details);
    await pumpEventQueue();
    expect(store.lines, ['app FormatException']);
    expect(store.entries.single.code, isNull);
    expect(log, hasLength(1));
    expect(log.single, contains('FormatException'));
    expect(log.single, contains('bad http://x.test/feed second line'));
    expect(presented, [details]);
  });

  test('an uncaught async error is recorded and printed, and the previous '
      'behaviour is kept (not handled)', () async {
    final store = FakeRecentErrorStore();
    installErrorHooks(store: store);
    final handled = PlatformDispatcher.instance.onError!(
      StateError('boom'),
      StackTrace.empty,
    );
    await pumpEventQueue();
    expect(handled, isFalse);
    expect(store.lines, ['app StateError']);
    expect(log.single, contains('StateError'));
    expect(log.single, contains('boom'));
  });

  test('a handler that was set before answers for the dispatcher', () async {
    PlatformDispatcher.instance.onError = (error, stack) => true;
    installErrorHooks(store: FakeRecentErrorStore());
    expect(
      PlatformDispatcher.instance.onError!(StateError('x'), StackTrace.empty),
      isTrue,
    );
  });

  test('without a store (background isolate) it only prints', () async {
    installErrorHooks();
    FlutterError.onError!(FlutterErrorDetails(exception: ArgumentError('a')));
    PlatformDispatcher.instance.onError!(StateError('b'), StackTrace.empty);
    expect(log, hasLength(2));
    expect(presented, hasLength(1));
  });

  test('the recorded entry never holds the message', () async {
    final store = FakeRecentErrorStore();
    installErrorHooks(store: store);
    PlatformDispatcher.instance.onError!(
      Exception('https://secret.example/feed?token=abc'),
      StackTrace.empty,
    );
    await pumpEventQueue();
    expect(store.entries.single.toString(), isNot(contains('secret')));
    expect(store.entries.single.kind, isNot(contains('http')));
    expect(store.entries.single.source, ErrorSource.app);
  });

  test(
    'a failing description or store never changes what happens next',
    () async {
      for (final store in [_ThrowingStore(), _RejectingStore()]) {
        FlutterError.onError = presented.add;
        PlatformDispatcher.instance.onError = (error, stack) => true;
        installErrorHooks(store: store);
        final details = FlutterErrorDetails(exception: _BrokenDescription());
        FlutterError.onError!(details);
        expect(presented.last, details);
        expect(
          PlatformDispatcher.instance.onError!(
            _BrokenDescription(),
            StackTrace.empty,
          ),
          isTrue,
        );
        await pumpEventQueue();
      }
    },
  );
}

class _BrokenDescription implements Exception {
  @override
  String toString() => throw StateError('no description');
}

class _ThrowingStore extends FakeRecentErrorStore {
  @override
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  }) => throw StateError('store broken');
}

class _RejectingStore extends FakeRecentErrorStore {
  @override
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  }) async => throw StateError('store rejected');
}
