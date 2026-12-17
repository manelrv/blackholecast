import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../domain/background_refresh.dart';

/// Id of the Android notification channel for new episodes.
const newEpisodesChannelId = 'com.blackholecast.app.new_episodes';

/// The one grouped notification replaces itself; it has a fixed id.
const _notificationId = 1;

/// [NewEpisodeNotifier] over `flutter_local_notifications`. Usable from the
/// UI isolate (permission, taps) and from the background worker (show). A tap
/// brings the app up (the plugin's default) and hands the payload to
/// [listenForTaps].
class LocalNotificationsNotifier implements NewEpisodeNotifier {
  LocalNotificationsNotifier({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<void>? _initialized;
  void Function(String? payload)? _onTap;

  Future<void> _init() => _initialized ??= _plugin
      .initialize(
        onDidReceiveNotificationResponse: (response) =>
            _onTap?.call(response.payload),
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          // The permission is asked when the user turns the switch on, not
          // when the plugin starts.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      )
      .then<void>((_) {});

  @override
  Future<void> listenForTaps(void Function(String? payload) onTap) async {
    _onTap = onTap;
    await _init();
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      onTap(launch!.notificationResponse?.payload);
    }
  }

  @override
  Future<bool> requestPermission() async {
    await _init();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return await android.requestNotificationsPermission() ?? false;
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      return await ios.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    }
    debugPrint('Notifications are not supported on this platform.');
    return false;
  }

  /// Whether the system lets the app post right now. Unknown counts as no.
  /// Never asks: only the Settings switch requests the permission.
  Future<bool> _mayPost() async {
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.areNotificationsEnabled() ?? false;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (ios != null) {
        return (await ios.checkPermissions())?.isEnabled ?? false;
      }
    } catch (e) {
      debugPrint('Notification permission check failed (${e.runtimeType}).');
    }
    return false;
  }

  /// Shows [notification] unless the permission was revoked (then nothing).
  @override
  Future<void> show(NewEpisodeNotification notification) async {
    await _init();
    if (!await _mayPost()) return;
    await _plugin.show(
      id: _notificationId,
      title: notification.title,
      body: notification.body,
      payload: notification.payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          newEpisodesChannelId,
          notification.channelName,
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          icon: '@mipmap/ic_launcher',
          autoCancel: true,
        ),
        iOS: const DarwinNotificationDetails(),
      ),
    );
  }
}
