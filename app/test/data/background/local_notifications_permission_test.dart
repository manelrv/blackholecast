import 'package:blackholecast/data/background/local_notifications_notifier.dart';
import 'package:blackholecast/domain/background_refresh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a worker does not post after Android permission is revoked', () async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'initialize' => true,
        'areNotificationsEnabled' => false,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await LocalNotificationsNotifier().show(
      const NewEpisodeNotification(
        title: '1 new episode',
        body: 'A podcast',
        channelName: 'New episodes',
      ),
    );

    expect(calls, contains('areNotificationsEnabled'));
    expect(calls, isNot(contains('show')));
    expect(calls, isNot(contains('requestNotificationsPermission')));
  });

  const notification = NewEpisodeNotification(
    title: '1 new episode',
    body: 'A podcast',
    channelName: 'New episodes',
  );
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  Future<List<String>> showOnIos({required bool enabled}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    IOSFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'initialize' => true,
        'checkPermissions' => <String, bool>{'isEnabled': enabled},
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await LocalNotificationsNotifier().show(notification);
    return calls;
  }

  test('iOS: does not post when notifications are not enabled', () async {
    final calls = await showOnIos(enabled: false);
    expect(calls, contains('checkPermissions'));
    expect(calls, isNot(contains('show')));
    expect(calls, isNot(contains('requestPermissions')));
  });

  test('iOS: posts when notifications are enabled', () async {
    final calls = await showOnIos(enabled: true);
    expect(calls, contains('show'));
    expect(calls, isNot(contains('requestPermissions')));
  });

  test('Android: posts when notifications are enabled', () async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'initialize' || 'areNotificationsEnabled' => true,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await LocalNotificationsNotifier().show(notification);
    expect(calls, contains('show'));
    expect(calls, isNot(contains('requestNotificationsPermission')));
  });

  test('an unknown permission state does not post', () async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'areNotificationsEnabled') {
        throw PlatformException(code: 'x');
      }
      return call.method == 'initialize' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await LocalNotificationsNotifier().show(notification);
    expect(calls, isNot(contains('show')));
  });

  test(
    'the payload goes to the system and a launching tap reaches the app',
    () async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Object? shownPayload;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
            return true;
          case 'areNotificationsEnabled':
            return true;
          case 'show':
            shownPayload = (call.arguments as Map)['payload'];
            return null;
          case 'getNotificationAppLaunchDetails':
            return <String, Object?>{
              'notificationLaunchedApp': true,
              'notificationResponse': <String, Object?>{
                'notificationResponseType': 0,
                'payload': 'episode:abc',
              },
            };
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final notifier = LocalNotificationsNotifier();
      await notifier.show(
        const NewEpisodeNotification(
          title: '1 new episode',
          body: 'A podcast',
          channelName: 'New episodes',
          payload: 'episode:abc',
        ),
      );
      expect(shownPayload, 'episode:abc');

      final taps = <String?>[];
      await notifier.listenForTaps(taps.add);
      expect(taps, ['episode:abc']);
    },
  );
}
