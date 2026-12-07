import 'package:flutter/services.dart';

import '../../domain/opml_files.dart';

/// [IncomingOpmlSource] over the `blackholecast/opml_open` method channel,
/// served by `AppDelegate.swift` (iOS, macOS) and `MainActivity.kt` (Android).
///
/// Warm start: native calls `open` with `{name, bytes}` (or `{name, error}`,
/// `error` being `tooLarge` or anything else for unreadable) while Dart
/// listens. Cold start: native keeps the files opened before Dart was ready;
/// [listen] collects them once with `takePending` (native then forwards later
/// files with `open`). Malformed payloads are ignored.
class MethodChannelIncomingOpmlSource implements IncomingOpmlSource {
  MethodChannelIncomingOpmlSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/opml_open');

  final MethodChannel _channel;

  @override
  void listen(void Function(OpenedOpmlFile file) onFile) {
    void deliver(Object? payload) {
      final file = _decode(payload);
      if (file != null) onFile(file);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') deliver(call.arguments);
    });
    _takePending(deliver);
  }

  Future<void> _takePending(void Function(Object?) deliver) async {
    try {
      final files = await _channel.invokeListMethod<Object?>('takePending');
      for (final payload in files ?? const <Object?>[]) {
        deliver(payload);
      }
    } on MissingPluginException {
      // No native side (tests, other platforms).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }

  OpenedOpmlFile? _decode(Object? payload) {
    if (payload is! Map) return null;
    final name = payload['name'];
    if (name is! String) return null;
    final error = payload['error'];
    if (error is String) {
      return OpenedOpmlFile(
        fileName: name,
        failure: error == 'tooLarge'
            ? OpenedOpmlFailure.tooLarge
            : OpenedOpmlFailure.unreadable,
      );
    }
    final bytes = payload['bytes'];
    if (bytes is! Uint8List) return null;
    return OpenedOpmlFile(fileName: name, bytes: bytes);
  }
}
