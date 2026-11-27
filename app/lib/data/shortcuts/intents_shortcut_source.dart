import 'package:flutter/services.dart';

import '../../domain/shortcuts.dart';

/// [IntentsShortcutSource] over the `blackholecast/shortcuts` method channel
/// served by the iOS App Intents (`ios/Runner/ShortcutBridge.swift`).
///
/// Warm start: Swift calls `run` with an action id while Dart listens.
/// Cold start: Swift keeps the ids of intents that ran before Dart was ready;
/// [listen] collects them once with `takePending` (Swift then forwards later
/// intents with `run`). Unknown ids are ignored.
class MethodChannelIntentsShortcutSource implements IntentsShortcutSource {
  MethodChannelIntentsShortcutSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/shortcuts');

  final MethodChannel _channel;

  @override
  void listen(void Function(ShortcutAction action) onAction) {
    void deliver(Object? id) {
      final action = id is String ? ShortcutAction.fromId(id) : null;
      if (action != null) onAction(action);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'run') deliver(call.arguments);
    });
    _takePending(deliver);
  }

  Future<void> _takePending(void Function(Object?) deliver) async {
    try {
      final ids = await _channel.invokeListMethod<Object?>('takePending');
      for (final id in ids ?? const <Object?>[]) {
        deliver(id);
      }
    } on MissingPluginException {
      // No native side (tests, other platforms).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }
}
