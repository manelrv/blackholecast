import 'package:flutter/services.dart';

import '../../domain/window_controls.dart';

/// [WindowControlsSource] over the `blackholecast/window_controls` method
/// channel served by `ios/Runner/WindowControlsBridge.swift`.
///
/// Dart asks with `get`; Swift pushes `inset(value)` when it changes. Values
/// are logical points; anything that is not a non-negative number is ignored
/// (`current` answers 0).
class MethodChannelWindowControlsSource implements WindowControlsSource {
  MethodChannelWindowControlsSource({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('blackholecast/window_controls');

  final MethodChannel _channel;

  static double? _parse(Object? value) =>
      value is num && value >= 0 ? value.toDouble() : null;

  @override
  Future<double> current() async {
    try {
      return _parse(await _channel.invokeMethod<Object?>('get')) ?? 0;
    } on MissingPluginException {
      return 0; // No native side (tests, other platforms).
    } on PlatformException {
      return 0;
    }
  }

  @override
  void listen(void Function(double inset) onInset) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'inset') return;
      final inset = _parse(call.arguments);
      if (inset != null) onInset(inset);
    });
  }
}
