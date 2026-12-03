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

  test('the Linux window methods send no argument', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final window = MethodChannelDesktopWindow();
    await window.minimize();
    await window.toggleMaximize();
    await window.toggleFullScreen();
    await window.close();
    expect(calls.map((c) => '${c.method}:${c.arguments}'), [
      'minimize:null',
      'toggleMaximize:null',
      'toggleFullScreen:null',
      'close:null',
    ]);
  });

  test('keep on top is supported unless the native side says no', () async {
    final window = MethodChannelDesktopWindow();
    // No native side (macOS answers nothing here): the default is yes.
    expect(await window.keepOnTopSupported(), isTrue);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'keepOnTopSupported');
      return false;
    });
    expect(await window.keepOnTopSupported(), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async => true);
    expect(await window.keepOnTopSupported(), isTrue);
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'x');
    });
    expect(await window.keepOnTopSupported(), isTrue);
  });

  test(
    'showWindowMenu is true only when the native side opened the menu',
    () async {
      final window = MethodChannelDesktopWindow();
      // No native side: nothing opened.
      expect(await window.showWindowMenu(), isFalse);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'showWindowMenu');
        return true;
      });
      expect(await window.showWindowMenu(), isTrue);
      messenger.setMockMethodCallHandler(channel, (call) async => false);
      expect(await window.showWindowMenu(), isFalse);
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'x');
      });
      expect(await window.showWindowMenu(), isFalse);
    },
  );

  test('the native side reports the maximized state', () async {
    final window = MethodChannelDesktopWindow();
    expect(window.maximized.value, isFalse);
    final seen = <bool>[];
    window.maximized.addListener(() => seen.add(window.maximized.value));
    Future<void> native(bool value) => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('maximized', value)),
      (_) {},
    );
    await native(true);
    expect(window.maximized.value, isTrue);
    await native(false);
    expect(window.maximized.value, isFalse);
    expect(seen, [true, false]);
  });
}
