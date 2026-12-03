import 'package:blackholecast/domain/desktop_window.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

/// A [DesktopWindow] that records its calls.
class FakeDesktopWindow implements DesktopWindow {
  FakeDesktopWindow({this.keepOnTop = true, this.windowMenu = true});

  final calls = <String>[];

  /// What [keepOnTopSupported] answers (false: a Wayland session).
  final bool keepOnTop;

  /// What [showWindowMenu] answers (false: the compositor refused).
  final bool windowMenu;

  /// The window's maximized state; a test sets it like the native side does.
  final maximizedNotifier = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get maximized => maximizedNotifier;

  @override
  Future<void> setPlayerOnly(bool on) async => calls.add('playerOnly:$on');

  @override
  Future<void> setAlwaysOnTop(bool on) async => calls.add('onTop:$on');

  @override
  Future<bool> keepOnTopSupported() async => keepOnTop;

  @override
  Future<bool> showWindowMenu() async {
    calls.add('windowMenu');
    return windowMenu;
  }

  @override
  Future<void> startDrag() async => calls.add('startDrag');

  @override
  Future<void> zoom() async => calls.add('zoom');

  @override
  Future<void> minimize() async => calls.add('minimize');

  @override
  Future<void> toggleMaximize() async => calls.add('toggleMaximize');

  @override
  Future<void> toggleFullScreen() async => calls.add('toggleFullScreen');

  @override
  Future<void> close() async => calls.add('close');
}
