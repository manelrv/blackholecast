import 'package:blackholecast/data/opml/incoming_opml_source.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('blackholecast/opml_open');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late List<Map<String, Object?>> pending;
  late int takeCalls;

  setUp(() {
    pending = [];
    takeCalls = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      if (call.method == 'takePending') {
        takeCalls++;
        final out = List<Map<String, Object?>>.of(pending);
        pending.clear();
        return out;
      }
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> nativeOpen(Object? file) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('open', file)),
      (_) {},
    );
  }

  Map<String, Object?> payload(String name, List<int> bytes) => {
    'name': name,
    'bytes': Uint8List.fromList(bytes),
  };

  test('an open call delivers the name and the bytes', () async {
    final got = <OpenedOpmlFile>[];
    MethodChannelIncomingOpmlSource().listen(got.add);
    await nativeOpen(payload('podcasts.opml', [1, 2, 3]));
    expect(got, hasLength(1));
    expect(got.single.fileName, 'podcasts.opml');
    expect(got.single.bytes, [1, 2, 3]);
    expect(got.single.failure, isNull);
  });

  test('files pending from a cold start arrive once, in order', () async {
    pending = [
      payload('a.opml', [1]),
      payload('b.opml', [2]),
    ];
    final got = <OpenedOpmlFile>[];
    MethodChannelIncomingOpmlSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect([for (final f in got) f.fileName], ['a.opml', 'b.opml']);
    expect(takeCalls, 1);
    await nativeOpen(payload('c.opml', [3]));
    expect(got, hasLength(3));
    expect(got.last.fileName, 'c.opml');
  });

  test('listening again (a new handshake) delivers only what is new', () async {
    pending = [
      payload('a.opml', [1]),
    ];
    final got = <OpenedOpmlFile>[];
    final source = MethodChannelIncomingOpmlSource();
    source.listen(got.add);
    await Future<void>.delayed(Duration.zero);
    pending = [
      payload('b.opml', [2]),
    ];
    source.listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect([for (final f in got) f.fileName], ['a.opml', 'b.opml']);
    expect(takeCalls, 2);
  });

  test('a native read failure arrives as a failure without bytes', () async {
    final got = <OpenedOpmlFile>[];
    MethodChannelIncomingOpmlSource().listen(got.add);
    await nativeOpen({'name': 'big.opml', 'error': 'tooLarge'});
    await nativeOpen({'name': 'x.opml', 'error': 'unreadable'});
    await nativeOpen({'name': 'y.opml', 'error': 'whatever'});
    expect(got.map((f) => f.failure), [
      OpenedOpmlFailure.tooLarge,
      OpenedOpmlFailure.unreadable,
      OpenedOpmlFailure.unreadable,
    ]);
    expect(got.every((f) => f.bytes == null), isTrue);
  });

  test('a malformed call is ignored', () async {
    final got = <OpenedOpmlFile>[];
    MethodChannelIncomingOpmlSource().listen(got.add);
    await nativeOpen(null);
    await nativeOpen('text');
    await nativeOpen({'name': 'no-bytes.opml'});
    expect(got, isEmpty);
  });

  test('a missing native side (no plugin) is harmless', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    final got = <OpenedOpmlFile>[];
    MethodChannelIncomingOpmlSource().listen(got.add);
    await Future<void>.delayed(Duration.zero);
    expect(got, isEmpty);
  });

  group('audio files (T5)', () {
    const staged = '/cache/incoming_audio/7d2f.mp3';

    test(
      'an audio payload carries the name and the scratch path, no bytes',
      () async {
        final got = <OpenedOpmlFile>[];
        MethodChannelIncomingOpmlSource().listen(got.add);
        await nativeOpen({
          'name': 'My song.mp3',
          'audio': true,
          'path': staged,
        });
        expect(got, hasLength(1));
        expect(got.single.audio, isTrue);
        expect(got.single.fileName, 'My song.mp3');
        expect(got.single.path, staged);
        expect(got.single.bytes, isNull);
        expect(got.single.failure, isNull);
      },
    );

    test('an audio file native could not copy arrives as unreadable', () async {
      final got = <OpenedOpmlFile>[];
      MethodChannelIncomingOpmlSource().listen(got.add);
      await nativeOpen({'name': 'a.mp3', 'audio': true, 'error': 'unreadable'});
      expect(got.single.audio, isTrue);
      expect(got.single.path, isNull);
      expect(got.single.failure, OpenedOpmlFailure.unreadable);
    });

    test('a path outside the incoming-audio folder is never trusted', () async {
      final got = <OpenedOpmlFile>[];
      MethodChannelIncomingOpmlSource().listen(got.add);
      for (final path in [
        '/storage/emulated/0/Music/a.mp3',
        '/cache/incoming_audio/../secret.mp3',
        'incoming_audio/a.mp3',
        '',
      ]) {
        await nativeOpen({'name': 'a.mp3', 'audio': true, 'path': path});
      }
      expect(got.map((f) => f.path), everyElement(isNull));
      expect(
        got.map((f) => f.failure),
        everyElement(OpenedOpmlFailure.unreadable),
      );
      expect(got, hasLength(4));
    });

    test(
      'an audio file native refused as too large keeps that reason',
      () async {
        final got = <OpenedOpmlFile>[];
        MethodChannelIncomingOpmlSource().listen(got.add);
        await nativeOpen({'name': 'a.wav', 'audio': true, 'error': 'tooLarge'});
        expect(got.single.audio, isTrue);
        expect(got.single.failure, OpenedOpmlFailure.tooLarge);
      },
    );

    test('an audio payload without a path or an error is ignored', () async {
      final got = <OpenedOpmlFile>[];
      MethodChannelIncomingOpmlSource().listen(got.add);
      await nativeOpen({'name': 'a.mp3', 'audio': true});
      expect(got, isEmpty);
    });

    test('an OPML payload keeps decoding as before', () async {
      final got = <OpenedOpmlFile>[];
      MethodChannelIncomingOpmlSource().listen(got.add);
      await nativeOpen(payload('podcasts.opml', [1, 2]));
      expect(got.single.audio, isFalse);
      expect(got.single.path, isNull);
      expect(got.single.bytes, [1, 2]);
    });
  });
}
