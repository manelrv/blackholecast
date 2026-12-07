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
}
