import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/services.dart';

import '../../domain/desktop_window.dart';

/// [DesktopWindow] over the `blackholecast/window` method channel served by
/// `macos/Runner/MainFlutterWindow.swift` and `linux/runner/my_application.cc`.
/// A missing or failing native side is ignored: the window just keeps its
/// size.
class MethodChannelDesktopWindow implements DesktopWindow {
  MethodChannelDesktopWindow({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('blackholecast/window') {
    // Linux reports every maximize and restore.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'maximized' && call.arguments is bool) {
        _maximized.value = call.arguments as bool;
      }
    });
  }

  final MethodChannel _channel;
  final _maximized = ValueNotifier<bool>(false);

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
  ValueListenable<bool> get maximized => _maximized;

  @override
  Future<void> setPlayerOnly(bool on) => _call('setPlayerOnly', on);

  @override
  Future<void> setAlwaysOnTop(bool on) => _call('setAlwaysOnTop', on);

  @override
  Future<bool> keepOnTopSupported() async {
    try {
      return await _channel.invokeMethod<bool>('keepOnTopSupported') ?? true;
    } on MissingPluginException {
      // macOS has no such question: it always can.
      return true;
    } on PlatformException {
      return true;
    }
  }

  @override
  Future<bool> showWindowMenu() async {
    try {
      return await _channel.invokeMethod<bool>('showWindowMenu') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> startDrag() => _call('startDrag');

  @override
  Future<void> zoom() => _call('zoom');

  @override
  Future<void> minimize() => _call('minimize');

  @override
  Future<void> toggleMaximize() => _call('toggleMaximize');

  @override
  Future<void> toggleFullScreen() => _call('toggleFullScreen');

  @override
  Future<void> close() => _call('close');
}
