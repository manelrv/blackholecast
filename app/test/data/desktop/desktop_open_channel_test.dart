import 'dart:convert';

import 'package:blackholecast/data/desktop/desktop_open_channel.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/domain/share_link.dart';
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

  DesktopOpenChannel make({bool windows = false}) => DesktopOpenChannel(
    windows: windows,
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
    final channel = make(windows: true);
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

  test('share links: kept from a cold start and forwarded by a second '
      'launch, each to the share listener only', () async {
    pending = ['blackholecast://share/abcd2345x', '/home/ana/a.opml'];
    final channel = make();
    final files = <OpenedOpmlFile>[];
    final links = <ShareLink>[];
    channel.opml.listen(files.add);
    channel.share.listen(links.add);
    await pumpEventQueue();
    expect(links, [const ShareLink('abcd2345x')]);
    expect(files.map((f) => f.fileName), ['a.opml']);

    await nativeOpen('https://share.blackholecast.com/wxyz6789k?t=30');
    await pumpEventQueue();
    expect(
      links.last,
      const ShareLink('wxyz6789k', startAt: Duration(seconds: 30)),
    );
    expect(files, hasLength(1));
    expect(takeCalls, 1, reason: 'one takePending for both kinds');
  });

  test(
    'a link that arrives before the share listener exists waits for it',
    () async {
      pending = ['blackholecast://share/abcd2345x'];
      final channel = make();
      channel.opml.listen((_) {});
      await pumpEventQueue();

      final links = <ShareLink>[];
      channel.share.listen(links.add);
      expect(links, [const ShareLink('abcd2345x')]);
    },
  );

  test('URLs never reach the reader through their extension: only the local '
      '.opml is read and opened', () async {
    pending = [
      'blackholecast://other/export.opml',
      'https://example.com/export.zip',
      '/home/ana/Podcasts.opml',
    ];
    final channel = make();
    final files = <OpenedOpmlFile>[];
    channel.opml.listen(files.add);
    await pumpEventQueue();
    expect(read, ['/home/ana/Podcasts.opml']);
    expect(files.map((f) => f.fileName), ['Podcasts.opml']);
  });

  test('one malformed link does not stop the ones after it', () async {
    pending = [
      'blackholecast://share/%zz',
      'https://share.blackholecast.com/abcd2345x?t=%zz',
      '/home/ana/a.opml',
    ];
    final channel = make();
    final files = <OpenedOpmlFile>[];
    final links = <ShareLink>[];
    channel.opml.listen(files.add);
    channel.share.listen(links.add);
    await pumpEventQueue();
    expect(files.map((f) => f.fileName), ['a.opml']);
    expect(links, [const ShareLink('abcd2345x')]);
  });

  test('on Linux an x:... argument is a URI and is never read', () async {
    pending = ['x:opaque?filename=feed.opml', '/home/ana/a.opml'];
    final channel = make();
    final files = <OpenedOpmlFile>[];
    channel.opml.listen(files.add);
    await pumpEventQueue();
    expect(read, ['/home/ana/a.opml']);
  });
}
