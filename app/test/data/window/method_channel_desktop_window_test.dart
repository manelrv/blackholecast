import 'package:blackholecast/data/window/method_channel_desktop_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('blackholecast/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('sends the methods with a bool argument', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final window = MethodChannelDesktopWindow();
    await window.setPlayerOnly(true);
    await window.setAlwaysOnTop(false);
    expect(calls.map((c) => '${c.method}:${c.arguments}'), [
      'setPlayerOnly:true',
      'setAlwaysOnTop:false',
    ]);
  });

  test('startDrag and zoom send no argument', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final window = MethodChannelDesktopWindow();
    await window.startDrag();
    await window.zoom();
    expect(calls.map((c) => '${c.method}:${c.arguments}'), [
      'startDrag:null',
      'zoom:null',
    ]);
  });

  test('a missing or failing native side is ignored', () async {
    final window = MethodChannelDesktopWindow();
    await window.setPlayerOnly(true); // no handler: MissingPluginException
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'x');
    });
    await window.setAlwaysOnTop(true);
    await window.startDrag();
    await window.zoom();
  });
}
