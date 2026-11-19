import 'package:blackholecast/data/background/workmanager_refresh_scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmanager/workmanager.dart';
import 'package:workmanager_apple/workmanager_apple.dart';

/// Runs the scheduler against the real iOS adapter of `workmanager`, whose
/// `isScheduledByUniqueName` is unsupported (it throws before any native
/// call), with the native side mocked.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('iOS submits the periodic refresh', () async {
    final previous = WorkmanagerPlatform.instance;
    WorkmanagerPlatform.instance = WorkmanagerApple();
    addTearDown(() => WorkmanagerPlatform.instance = previous);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    for (final method in [
      'initialize',
      'isScheduledByUniqueName',
      'getWorkInfoByUniqueName',
      'registerPeriodicTask',
    ]) {
      final channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.workmanager_platform_interface.'
        'WorkmanagerHostApi.$method',
        WorkmanagerHostApi.pigeonChannelCodec,
      );
      messenger.setMockDecodedMessageHandler<Object?>(channel, (_) async {
        calls.add(method);
        return <Object?>[method == 'isScheduledByUniqueName' ? false : null];
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler(channel, null));
    }

    await WorkmanagerRefreshScheduler().ensureScheduled();
    expect(calls, contains('registerPeriodicTask'));
  });
}
