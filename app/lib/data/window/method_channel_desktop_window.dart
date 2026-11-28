import 'package:flutter/services.dart';

import '../../domain/desktop_window.dart';

/// [DesktopWindow] over the `blackholecast/window` method channel served by
/// `macos/Runner/MainFlutterWindow.swift`. A missing or failing native side
/// is ignored: the window just keeps its size.
class MethodChannelDesktopWindow implements DesktopWindow {
  MethodChannelDesktopWindow({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/window');

  final MethodChannel _channel;

  Future<void> _call(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // No native side (tests, other platforms).
    } on PlatformException {
      // The window stays as it is.
    }
  }

  @override
  Future<void> setPlayerOnly(bool on) => _call('setPlayerOnly', on);

  @override
  Future<void> setAlwaysOnTop(bool on) => _call('setAlwaysOnTop', on);

  @override
  Future<void> startDrag() => _call('startDrag');

  @override
  Future<void> zoom() => _call('zoom');
}
