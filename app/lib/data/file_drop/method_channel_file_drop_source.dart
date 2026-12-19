import 'package:flutter/services.dart';

import '../../domain/file_drop.dart';

/// [FileDropSource] over two method channels served by `AppDelegate.swift`
/// and `MainFlutterWindow.swift` (macOS).
///
/// `blackholecast/file_drop`: native calls `drop` with `{paths: [...]}` when
/// files are dropped, once [listen] has collected what was dropped before
/// Dart was ready with `takePending` (native keeps those until then, so none
/// is lost or evicted); Dart calls `release` with `{path}` when it is done
/// with a file, and `unavailable` when it will never listen (the start-up
/// error screen).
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
    void Function(List<String> paths)? onEarly,
  }) {
    List<String> pathsOf(Object? payload) {
      final paths = payload is Map ? payload['paths'] : null;
      return paths is List
          ? paths.whereType<String>().toList(growable: false)
          : const [];
    }

    void deliver(Object? payload) {
      final list = pathsOf(payload);
      if (list.isNotEmpty) onDrop(list);
    }

    _hoverChannel.setMethodCallHandler((call) async {
      final arguments = call.arguments;
      if (call.method == 'hover' && arguments is bool) onHover(arguments);
    });
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'drop') deliver(call.arguments);
    });
    _takePending((early) {
      final all = [for (final drop in early) ...pathsOf(drop)];
      if (all.isNotEmpty) (onEarly ?? onDrop)(all);
    });
  }

  Future<void> _takePending(void Function(List<Object?> drops) deliver) async {
    try {
      final drops = await _channel.invokeListMethod<Object?>('takePending');
      deliver(drops ?? const <Object?>[]);
    } on MissingPluginException {
      // No native side (tests).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }

  /// Tells native that this process will never listen (it shows the start-up
  /// error screen), so it refuses drops instead of keeping them.
  Future<void> declineDrops() async {
    try {
      await _channel.invokeMethod<void>('unavailable');
    } on MissingPluginException {
      // No native side.
    } on PlatformException {
      // Nothing to tell.
    }
  }

  @override
  void release(String path) {
    _channel
        .invokeMethod<void>('release', {'path': path})
        .catchError((Object _) {});
  }
}
