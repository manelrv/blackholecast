import 'package:blackholecast/data/file_drop/method_channel_file_drop_source.dart';
import 'package:blackholecast/domain/file_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> _file(String path, int token) => {
  'path': path,
  'token': token,
};

List<(String, int)> _view(List<DroppedFile> files) => [
  for (final f in files) (f.path, f.token),
];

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
    final drops = <List<DroppedFile>>[];
    MethodChannelFileDropSource().listen(
      onHover: hovers.add,
      onDrop: drops.add,
    );
    await native(hoverChannel, 'hover', true);
    await native(hoverChannel, 'hover', false);
    await native(channel, 'drop', {
      'files': [_file('/a/One.mp3', 1), _file('/a/Two.flac', 2)],
    });
    expect(hovers, [true, false]);
    expect(drops.map(_view), [
      [('/a/One.mp3', 1), ('/a/Two.flac', 2)],
    ]);
  });

  test('what native could not hand over reaches onIssue, with the files it '
      'could', () async {
    final issues = <(DropIssue, int)>[];
    final drops = <List<DroppedFile>>[];
    MethodChannelFileDropSource().listen(
      onHover: (_) {},
      onDrop: drops.add,
      onIssue: (issue, count) => issues.add((issue, count)),
    );
    await native(channel, 'drop', {
      'files': [_file('/a/One.mp3', 1)],
      'unreadable': 2,
    });
    await native(channel, 'drop', {'files': [], 'tooMany': true});
    await native(channel, 'drop', {'files': [], 'unreadable': 0});
    expect(issues, [(DropIssue.unreadable, 2), (DropIssue.tooMany, 0)]);
    expect(drops.map(_view), [
      [('/a/One.mp3', 1)],
    ]);
  });

  test('an early drop that only carries an issue reaches onIssue', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        {'files': [], 'unreadable': 3},
      ];
    });
    final issues = <(DropIssue, int)>[];
    final early = <List<DroppedFile>>[];
    MethodChannelFileDropSource(keepDropBoundaries: true).listen(
      onHover: (_) {},
      onDrop: (_) {},
      onEarly: early.add,
      onIssue: (issue, count) => issues.add((issue, count)),
    );
    await Future<void>.delayed(Duration.zero);
    expect(issues, [(DropIssue.unreadable, 3)]);
    expect(early, isEmpty);
  });

  test('listening collects the drops that came before, all together', () async {
    var asked = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takePending') return null;
      asked++;
      return [
        {
          'files': [_file('/a/One.mp3', 1)],
        },
        {
          'files': [_file('/a/Two.mp3', 2), _file('/a/Three.mp3', 3)],
        },
      ];
    });
    final drops = <List<DroppedFile>>[];
    final early = <List<DroppedFile>>[];
    MethodChannelFileDropSource().listen(
      onHover: (_) {},
      onDrop: drops.add,
      onEarly: early.add,
    );
    await Future<void>.delayed(Duration.zero);
    expect(asked, 1);
    expect(drops, isEmpty);
    expect(early.map(_view), [
      [('/a/One.mp3', 1), ('/a/Two.mp3', 2), ('/a/Three.mp3', 3)],
    ]);
  });

  test('keeping the drop boundaries (Windows, Linux): each early drop is '
      'its own delivery, in order', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        {
          'files': [_file('/a/One.opml', 1)],
        },
        {
          'files': [_file('/a/Two.opml', 2), _file('/a/Three.mp3', 3)],
        },
      ];
    });
    final early = <List<DroppedFile>>[];
    MethodChannelFileDropSource(keepDropBoundaries: true)
        .listen(onHover: (_) {}, onDrop: (_) {}, onEarly: early.add);
    await Future<void>.delayed(Duration.zero);
    expect(early.map(_view), [
      [('/a/One.opml', 1)],
      [('/a/Two.opml', 2), ('/a/Three.mp3', 3)],
    ]);
  });

  test('without an early listener the early drops go to onDrop', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        {
          'files': [_file('/a/One.mp3', 7)],
        },
      ];
    });
    final drops = <List<DroppedFile>>[];
    MethodChannelFileDropSource().listen(onHover: (_) {}, onDrop: drops.add);
    await Future<void>.delayed(Duration.zero);
    expect(drops.map(_view), [
      [('/a/One.mp3', 7)],
    ]);
  });

  test('release tells native which delivery is done', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    MethodChannelFileDropSource().release(5);
    await Future<void>.delayed(Duration.zero);
    expect(calls.single.method, 'release');
    expect(calls.single.arguments, {'token': 5});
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
    final drops = <List<DroppedFile>>[];
    MethodChannelFileDropSource().listen(
      onHover: hovers.add,
      onDrop: drops.add,
    );
    await native(hoverChannel, 'hover', 'yes');
    await native(channel, 'drop', 'nope');
    await native(channel, 'drop', {'files': []});
    await native(channel, 'drop', {
      'files': [
        {'path': 1, 'token': 1},
        {'path': '/a/x.mp3'},
        null,
      ],
    });
    await native(channel, 'other', null);
    expect(hovers, isEmpty);
    expect(drops, isEmpty);
  });
}
