import 'package:flutter/services.dart';

import '../../domain/share_link.dart';

/// [IncomingShareSource] over the `blackholecast/share_open` method channel,
/// served by `ShareOpenBridge` (`ios/Runner/AppDelegate.swift`) and
/// `ShareOpenBridge.kt` (Android).
///
/// Warm start: native calls `open` with the URL as a string while Dart
/// listens. Cold start: native keeps the URLs that arrived before Dart was
/// ready; [listen] collects them once with `takePending` (native then forwards
/// later URLs with `open`). A payload that is not one of our share links
/// ([parseShareLink]) is ignored.
class MethodChannelIncomingShareSource implements IncomingShareSource {
  MethodChannelIncomingShareSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/share_open');

  final MethodChannel _channel;

  @override
  void listen(void Function(ShareLink link) onLink) {
    void deliver(Object? url) {
      final link = url is String ? parseShareLink(url) : null;
      if (link != null) onLink(link);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') deliver(call.arguments);
    });
    _takePending(deliver);
  }

  Future<void> _takePending(void Function(Object?) deliver) async {
    try {
      final urls = await _channel.invokeListMethod<Object?>('takePending');
      for (final url in urls ?? const <Object?>[]) {
        deliver(url);
      }
    } on MissingPluginException {
      // No native side (tests, other platforms).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }
}
