import 'dart:convert';

import 'package:blackholecast/data/desktop/desktop_open_channel.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('blackholecast/desktop_open');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<Object?> pending;
  late int takeCalls;
  late List<String> read;

  setUp(() {
    pending = [];
    takeCalls = 0;
    read = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      if (call.method == 'takePending') {
        takeCalls++;
        final out = List<Object?>.of(pending);
        pending.clear();
        return out;
      }
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  DesktopOpenChannel make() => DesktopOpenChannel(
    reader: (path) async {
      read.add(path);
      return OpenedOpmlFile(
        fileName: path.split(RegExp(r'[/\\]')).last,
        bytes: utf8.encode('<opml/>'),
      );
    },
  );

  Future<void> nativeOpen(Object? arg) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('open', arg)),
      (_) {},
    );
  }

  test('a cold start: the files native kept are delivered once each, in '
      'order, and anything else is ignored', () async {
    pending = [r'C:\Users\Ana\Podcasts.opml', '/home/ana/export.zip', '--flag'];
    final channel = make();
    final files = <OpenedOpmlFile>[];
    channel.opml.listen(files.add);
    await pumpEventQueue();
    expect(takeCalls, 1);
    expect(files.map((f) => f.fileName), ['Podcasts.opml', 'export.zip']);
    expect(files.first.bytes, utf8.encode('<opml/>'));
    expect(read, [r'C:\Users\Ana\Podcasts.opml', '/home/ana/export.zip']);
  });

  test('a warm start: a path forwarded by a second launch arrives', () async {
    final channel = make();
    final files = <OpenedOpmlFile>[];
    channel.opml.listen(files.add);
    await pumpEventQueue();

    await nativeOpen('/home/ana/a.opml');
    await pumpEventQueue();
    expect(files.single.fileName, 'a.opml');
    expect(takeCalls, 1);
  });

  test(
    'malformed or foreign payloads are ignored and nothing is read',
    () async {
      pending = [42, null, '', '/home/ana/song.mp3', 'https://example.com/x'];
      final channel = make();
      final files = <OpenedOpmlFile>[];
      channel.opml.listen(files.add);
      await pumpEventQueue();
      await nativeOpen(['not', 'a', 'string']);
      await pumpEventQueue();
      expect(files, isEmpty);
      expect(read, isEmpty);
    },
  );

  test('no native side: listening does not throw', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    final channel = make();
    channel.opml.listen((_) {});
    await pumpEventQueue();
  });
}
