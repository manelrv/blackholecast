import 'package:blackholecast/data/file_drop/method_channel_file_drop_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('blackholecast/file_drop');
  const hoverChannel = MethodChannel('blackholecast/file_drop_hover');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> native(MethodChannel on, String method, Object? arguments) =>
      messenger.handlePlatformMessage(
        on.name,
        on.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
    hoverChannel.setMethodCallHandler(null);
  });

  test('hover and drop calls reach the listeners', () async {
    final hovers = <bool>[];
    final drops = <List<String>>[];
    MethodChannelFileDropSource().listen(
      onHover: hovers.add,
      onDrop: drops.add,
    );
    await native(hoverChannel, 'hover', true);
    await native(hoverChannel, 'hover', false);
    await native(channel, 'drop', {
      'paths': ['/a/One.mp3', '/a/Two.flac'],
    });
    expect(hovers, [true, false]);
    expect(drops, [
      ['/a/One.mp3', '/a/Two.flac'],
    ]);
  });

  test('listening collects the drops that came before, all together', () async {
    var asked = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takePending') return null;
      asked++;
      return [
        {
          'paths': ['/a/One.mp3'],
        },
        {
          'paths': ['/a/Two.mp3', '/a/Three.mp3'],
        },
      ];
    });
    final drops = <List<String>>[];
    final early = <List<String>>[];
    MethodChannelFileDropSource().listen(
      onHover: (_) {},
      onDrop: drops.add,
      onEarly: early.add,
    );
    await Future<void>.delayed(Duration.zero);
    expect(asked, 1);
    expect(drops, isEmpty);
    expect(early, [
      ['/a/One.mp3', '/a/Two.mp3', '/a/Three.mp3'],
    ]);
  });

  test('without an early listener the early drops go to onDrop', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        {
          'paths': ['/a/One.mp3'],
        },
      ];
    });
    final drops = <List<String>>[];
    MethodChannelFileDropSource().listen(onHover: (_) {}, onDrop: drops.add);
    await Future<void>.delayed(Duration.zero);
    expect(drops, [
      ['/a/One.mp3'],
    ]);
  });

  test('release tells native which path is done', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    MethodChannelFileDropSource().release('/a/One.mp3');
    await Future<void>.delayed(Duration.zero);
    expect(calls.single.method, 'release');
    expect(calls.single.arguments, {'path': '/a/One.mp3'});
  });

  test('declineDrops tells native this side never listens', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    await MethodChannelFileDropSource().declineDrops();
    expect(calls, ['unavailable']);
  });

  test('malformed payloads and unknown calls are ignored', () async {
    final hovers = <bool>[];
    final drops = <List<String>>[];
    MethodChannelFileDropSource().listen(
      onHover: hovers.add,
      onDrop: drops.add,
    );
    await native(hoverChannel, 'hover', 'yes');
    await native(channel, 'drop', 'nope');
    await native(channel, 'drop', {'paths': []});
    await native(channel, 'drop', {
      'paths': [1, null],
    });
    await native(channel, 'other', null);
    expect(hovers, isEmpty);
    expect(drops, isEmpty);
  });
}
