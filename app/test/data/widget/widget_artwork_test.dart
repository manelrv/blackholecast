import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/widget/widget_artwork.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('bhc_widget_art'));
  tearDown(() => dir.deleteSync(recursive: true));

  FileWidgetArtwork store(
    http.Client client, {
    Future<Uint8List?> Function(Uint8List, int)? resize,
  }) => FileWidgetArtwork(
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
      expect(dir.listSync(), hasLength(1));
    },
  );

  test('a new image replaces the stored file', () async {
    final art = store(MockClient((_) async => http.Response.bytes([1], 200)));
    await art.fetch(Uri.parse('https://img.test/a.jpg'));
    final path = await art.fetch(Uri.parse('https://img.test/b.jpg'));
    expect(dir.listSync(), hasLength(1));
    expect(File(path!).existsSync(), isTrue);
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
}
