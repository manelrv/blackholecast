import 'package:flutter/services.dart';

import '../../domain/file_drop.dart';

/// [FileDropSource] over two method channels served by `AppDelegate.swift`
/// and `MainFlutterWindow.swift` (macOS).
///
/// `blackholecast/file_drop`: native calls `drop` with `{paths: [...]}` when
/// files are dropped, once [listen] has collected what was dropped before
/// Dart was ready with `takePending` (native keeps those until then, so none
/// is lost or evicted); Dart calls `release` with `{path}` when it is done
/// with a file.
///
/// `blackholecast/file_drop_hover`: native calls `hover` with a bool while
/// files are dragged over the window. A channel of its own, and not queued:
/// a hover must never push a drop out of the engine's channel buffer.
///
/// Malformed payloads are ignored.
class MethodChannelFileDropSource implements FileDropSource {
  MethodChannelFileDropSource({
    MethodChannel? channel,
    MethodChannel? hoverChannel,
  }) : _channel = channel ?? const MethodChannel('blackholecast/file_drop'),
       _hoverChannel =
           hoverChannel ?? const MethodChannel('blackholecast/file_drop_hover');

  final MethodChannel _channel;
  final MethodChannel _hoverChannel;

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<String> paths) onDrop,
  }) {
    void deliver(Object? payload) {
      final paths = payload is Map
          ? payload['paths']
          : payload is List
          ? payload
          : null;
      if (paths is! List) return;
      final list = paths.whereType<String>().toList(growable: false);
      if (list.isNotEmpty) onDrop(list);
    }

    _hoverChannel.setMethodCallHandler((call) async {
      final arguments = call.arguments;
      if (call.method == 'hover' && arguments is bool) onHover(arguments);
    });
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'drop') deliver(call.arguments);
    });
    _takePending(deliver);
  }

  Future<void> _takePending(void Function(Object?) deliver) async {
    try {
      final drops = await _channel.invokeListMethod<Object?>('takePending');
      for (final drop in drops ?? const <Object?>[]) {
        deliver(drop);
      }
    } on MissingPluginException {
      // No native side (tests).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }

  @override
  void release(String path) {
    _channel
        .invokeMethod<void>('release', {'path': path})
        .catchError((Object _) {});
  }
}
