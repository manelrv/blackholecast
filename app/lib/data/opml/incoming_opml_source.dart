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
///
/// An audio file (T5) arrives as `{name, audio: true, path}` (or `{name,
/// audio: true, error}`): native copied it to a scratch file, because audio is
/// too big for the byte payload. A `path` outside the incoming-audio folder
/// ([isIncomingAudioPath]) is not trusted: the file arrives as unreadable.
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
    if (payload['audio'] == true) {
      final path = payload['path'];
      if (error is String) {
        return OpenedOpmlFile(
          fileName: name,
          audio: true,
          failure: error == 'tooLarge'
              ? OpenedOpmlFailure.tooLarge
              : OpenedOpmlFailure.unreadable,
        );
      }
      if (path is! String) return null;
      return isIncomingAudioPath(path)
          ? OpenedOpmlFile(fileName: name, audio: true, path: path)
          : OpenedOpmlFile(
              fileName: name,
              audio: true,
              failure: OpenedOpmlFailure.unreadable,
            );
    }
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
