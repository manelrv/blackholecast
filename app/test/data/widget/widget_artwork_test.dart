import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:blackholecast/data/widget/widget_artwork.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('bhc_widget_art'));
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> names() =>
      dir.listSync().map((e) => e.path.split('/').last).toList();

  FileWidgetArtwork store(
    http.Client client, {
    Future<Uint8List?> Function(Uint8List, int)? resize,
    Duration timeout = const Duration(seconds: 15),
  }) => FileWidgetArtwork(
    timeout: timeout,
    client: client,
    directory: () async => dir,
    resize: resize ?? (bytes, max) async => Uint8List.fromList([...bytes, 9]),
    userAgent: 'Test/1',
  );

  test(
    'downloads, downscales to 256 and stores a file in the directory',
    () async {
      int? asked;
      String? agent;
      final art = store(
        MockClient((request) async {
          agent = request.headers['user-agent'];
          return http.Response.bytes([1, 2, 3], 200);
        }),
        resize: (bytes, max) async {
          asked = max;
          return Uint8List.fromList([7, 7]);
        },
      );
      final path = await art.fetch(
        Uri.parse('https://img.test/a.jpg?t=secret'),
      );
      expect(asked, 256);
      expect(agent, 'Test/1');
      expect(path, startsWith(dir.path));
      expect(File(path!).readAsBytesSync(), [7, 7]);
      expect(path, isNot(contains('secret')));
      expect(path, isNot(contains('img.test')));
      expect(
        names(),
        unorderedEquals(['widget_artwork.png', 'widget_artwork.key']),
      );
    },
  );

  test('a new image replaces the stored file', () async {
    final art = store(MockClient((_) async => http.Response.bytes([1], 200)));
    await art.fetch(Uri.parse('https://img.test/a.jpg'));
    final path = await art.fetch(Uri.parse('https://img.test/b.jpg'));
    expect(
      names(),
      unorderedEquals(['widget_artwork.png', 'widget_artwork.key']),
    );
    expect(File(path!).existsSync(), isTrue);
  });

  var wasCancelled = false;
  setUp(() => wasCancelled = false);

  group('a response that is not read is released', () {
    Future<bool> cancelled({required int status, int? length}) async {
      final body = StreamController<List<int>>(
        onCancel: () => wasCancelled = true,
      );
      addTearDown(() => body.close());
      final client = _StreamClient(
        http.StreamedResponse(body.stream, status, contentLength: length),
      );
      expect(
        await store(client).fetch(Uri.parse('https://img.test/a')),
        isNull,
      );
      return wasCancelled;
    }

    test('a bad status cancels the body', () async {
      expect(await cancelled(status: 404), isTrue);
    });

    test('a declared oversize cancels the body', () async {
      expect(await cancelled(status: 200, length: 9 * 1024 * 1024), isTrue);
    });
  });

  test('only http(s), 200 and a decodable image give a file', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('no', 404);
    });
    expect(await store(client).fetch(Uri.parse('file:///etc/passwd')), isNull);
    expect(calls, 0);
    expect(await store(client).fetch(Uri.parse('https://img.test/a')), isNull);
    final bad = store(
      MockClient((_) async => http.Response.bytes([1], 200)),
      resize: (_, _) async => null,
    );
    expect(await bad.fetch(Uri.parse('https://img.test/a')), isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('a network error gives no file', () async {
    final art = store(MockClient((_) async => throw http.ClientException('x')));
    expect(await art.fetch(Uri.parse('https://img.test/a')), isNull);
  });

  test('a body over 8 MB is aborted while streaming', () async {
    var sent = 0;
    final client = MockClient.streaming((request, _) async {
      Stream<List<int>> chunks() async* {
        for (var i = 0; i < 100; i++) {
          sent++;
          yield Uint8List(1024 * 1024);
        }
      }

      return http.StreamedResponse(chunks(), 200);
    });
    var resized = false;
    final art = store(
      client,
      resize: (b, m) async {
        resized = true;
        return b;
      },
    );
    expect(await art.fetch(Uri.parse('https://img.test/big')), isNull);
    expect(resized, isFalse);
    expect(sent, lessThan(12));
    expect(dir.listSync(), isEmpty);
  });

  test('a declared length over 8 MB is refused before the body', () async {
    final client = MockClient.streaming((request, _) async {
      Stream<List<int>> chunks() async* {
        yield [1];
      }

      return http.StreamedResponse(
        chunks(),
        200,
        contentLength: 9 * 1024 * 1024,
      );
    });
    expect(await store(client).fetch(Uri.parse('https://img.test/b')), isNull);
    expect(names(), isEmpty);
  });

  test('a request that never answers times out', () async {
    final never = Completer<http.StreamedResponse>();
    final art = store(
      MockClient.streaming((_, _) => never.future),
      timeout: const Duration(milliseconds: 50),
    );
    expect(await art.fetch(Uri.parse('https://img.test/slow')), isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('a body that stalls times out', () async {
    final body = StreamController<List<int>>();
    final art = store(
      MockClient.streaming(
        (_, _) async => http.StreamedResponse(body.stream, 200),
      ),
      timeout: const Duration(milliseconds: 50),
    );
    body.add([1]);
    expect(await art.fetch(Uri.parse('https://img.test/stall')), isNull);
    expect(dir.listSync(), isEmpty);
    await body.close();
  });

  test('a superseded load never overwrites the current file', () async {
    final gateA = Completer<void>();
    final gateB = Completer<void>();
    final art = FileWidgetArtwork(
      client: MockClient(
        (r) async => http.Response.bytes(r.url.path == '/a' ? [1] : [2], 200),
      ),
      directory: () async => dir,
      userAgent: 'T',
      resize: (bytes, _) async {
        await (bytes.first == 1 ? gateA : gateB).future;
        return Uint8List.fromList(bytes);
      },
    );
    var aCurrent = true;
    final a = art.fetch(
      Uri.parse('https://img.test/a'),
      isCurrent: () => aCurrent,
    );
    await pumpEventQueue();
    aCurrent = false; // B starts and supersedes A
    final b = art.fetch(Uri.parse('https://img.test/b'), isCurrent: () => true);
    await pumpEventQueue();
    gateB.complete();
    final pathB = await b;
    gateA.complete(); // A finishes last
    expect(await a, isNull);
    expect(File(pathB!).readAsBytesSync(), [2]);
    expect(names().where((n) => n.endsWith('.tmp')), isEmpty);
    expect(names(), contains('widget_artwork.png'));
  });

  test('the file already stored for the same image is reused', () async {
    var requests = 0;
    final art = store(
      MockClient((_) async {
        requests++;
        return http.Response.bytes([1], 200);
      }),
    );
    final first = await art.fetch(Uri.parse('https://img.test/a.jpg'));
    final again = await art.fetch(Uri.parse('https://img.test/a.jpg'));
    expect(again, first);
    expect(requests, 1);
    expect(dir.listSync().map((e) => e.path), isNot(contains('img.test')));
    await art.fetch(Uri.parse('https://img.test/b.jpg'));
    expect(requests, 2);
  });

  test('resizeToPng keeps the aspect ratio within the maximum side', () async {
    final png = await _png(1024, 512);
    final out = await resizeToPng(png, 256);
    final image = await _decode(out!);
    expect((image.width, image.height), (256, 128));
    expect(await resizeToPng(Uint8List.fromList([1, 2, 3]), 256), isNull);
  });
}

Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  return (await codec.getNextFrame()).image;
}

class _StreamClient extends http.BaseClient {
  _StreamClient(this.response);
  final http.StreamedResponse response;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      response;
}
