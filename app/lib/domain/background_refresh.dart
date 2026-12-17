/// Background feed refresh and the new-episode notification (S8, S9).
///
/// Pure Dart: the platform pieces (`workmanager`, `flutter_local_notifications`)
/// live in `data/background/`.
library;

/// Keeps the periodic background refresh registered with the system
/// (Android WorkManager, iOS BGAppRefreshTask).
abstract interface class BackgroundRefreshScheduler {
  /// Registers the periodic refresh unless it is already registered. Safe to
  /// call on every app start.
  Future<void> ensureScheduled();
}

/// Text of the one grouped notification, already localized.
class NewEpisodeNotification {
  const NewEpisodeNotification({
    required this.title,
    required this.body,
    required this.channelName,
    this.payload,
  });

  final String title;
  final String body;

  /// Name of the Android notification channel the notification belongs to.
  final String channelName;

  /// What a tap opens, opaque to the system: the browse id of the episode
  /// when the notification is about exactly one (no feed URL or guid, which
  /// may carry a login or a token); null for several, which opens Home's new
  /// episodes.
  final String? payload;

  @override
  bool operator ==(Object other) =>
      other is NewEpisodeNotification &&
      other.title == title &&
      other.body == body &&
      other.channelName == channelName &&
      other.payload == payload;

  @override
  int get hashCode => Object.hash(title, body, channelName, payload);

  @override
  String toString() =>
      'NewEpisodeNotification($title | $body | $channelName | $payload)';
}

/// Posts the new-episode notification and asks the system for permission.
abstract interface class NewEpisodeNotifier {
  /// Asks the user for the notification permission (Android 13+ runtime
  /// permission, iOS alert/badge/sound). True when notifications may be shown.
  Future<bool> requestPermission();

  /// Shows [notification], replacing the previous one.
  Future<void> show(NewEpisodeNotification notification);

  /// Calls [onTap] with the payload of the notification the user taps while
  /// the app runs, and once with the payload of the one that launched the app
  /// (if it was launched by a tap). Meant for the UI isolate only.
  Future<void> listenForTaps(void Function(String? payload) onTap);
}
