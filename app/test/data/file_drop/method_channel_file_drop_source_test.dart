import 'package:blackholecast/data/file_drop/method_channel_file_drop_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('blackholecast/file_drop');

  Future<void> native(String method, Object? arguments) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall(method, arguments)),
            (_) {},
          );

  test('hover and drop calls reach the listeners', () async {
    final hovers = <bool>[];
    final drops = <List<String>>[];
    MethodChannelFileDropSource().listen(
      onHover: hovers.add,
      onDrop: drops.add,
    );
    await native('hover', true);
    await native('hover', false);
    await native('drop', {
      'paths': ['/a/One.mp3', '/a/Two.flac'],
    });
    expect(hovers, [true, false]);
    expect(drops, [
      ['/a/One.mp3', '/a/Two.flac'],
    ]);
  });

  test('malformed payloads and unknown calls are ignored', () async {
    final hovers = <bool>[];
    final drops = <List<String>>[];
    MethodChannelFileDropSource().listen(
      onHover: hovers.add,
      onDrop: drops.add,
    );
    await native('hover', 'yes');
    await native('drop', 'nope');
    await native('drop', {'paths': []});
    await native('drop', {
      'paths': [1, null],
    });
    await native('other', null);
    expect(hovers, isEmpty);
    expect(drops, isEmpty);
  });
}
