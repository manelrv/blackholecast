import 'package:flutter/services.dart';

import '../../domain/file_drop.dart';

/// [FileDropSource] over the `blackholecast/file_drop` method channel, served
/// by `MainFlutterWindow.swift` (macOS): native calls `hover` with a bool
/// while files are dragged over the window and `drop` with `{paths: [...]}`
/// when they are dropped. Malformed payloads are ignored.
class MethodChannelFileDropSource implements FileDropSource {
  MethodChannelFileDropSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/file_drop');

  final MethodChannel _channel;

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<String> paths) onDrop,
  }) {
    _channel.setMethodCallHandler((call) async {
      final arguments = call.arguments;
      switch (call.method) {
        case 'hover':
          if (arguments is bool) onHover(arguments);
        case 'drop':
          final paths = arguments is Map ? arguments['paths'] : null;
          if (paths is List) {
            final list = paths.whereType<String>().toList(growable: false);
            if (list.isNotEmpty) onDrop(list);
          }
      }
    });
  }
}
