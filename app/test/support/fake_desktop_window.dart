import 'package:blackholecast/domain/desktop_window.dart';

/// A [DesktopWindow] that records its calls.
class FakeDesktopWindow implements DesktopWindow {
  final calls = <String>[];

  @override
  Future<void> setPlayerOnly(bool on) async => calls.add('playerOnly:$on');

  @override
  Future<void> setAlwaysOnTop(bool on) async => calls.add('onTop:$on');

  @override
  Future<void> startDrag() async => calls.add('startDrag');

  @override
  Future<void> zoom() async => calls.add('zoom');
}
