import 'package:blackholecast/data/player/stream_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Finding the stream behind a `.pls` or `.m3u` station URL (S4.6).
void main() {
  StreamResolver resolver(
    Future<http.Response> Function(http.Request) answer, {
    int maxBytes = 64 * 1024,
  }) => StreamResolver(
    createClient: () => MockClient(answer),
    maxBytes: maxBytes,
  );

  test('a URL that is not a playlist is the stream, never fetched', () async {
    var fetched = 0;
    final r = resolver((_) async {
      fetched++;
      return http.Response('', 200);
    });
    expect(
      await r.resolve('https://s.test/live.mp3'),
      'https://s.test/live.mp3',
    );
    expect(
      await r.resolve('https://s.test/live.m3u8'),
      'https://s.test/live.m3u8',
    );
    expect(fetched, 0);
    r.dispose();
  });

  test('the request carries the app User-Agent', () async {
    String? agent;
    final r = resolver((request) async {
      agent = request.headers['User-Agent'];
      return http.Response('https://s.test/a\n', 200);
    });
    await r.resolve('https://s.test/p.m3u');
    expect(agent, isNotNull);
    expect(agent, isNotEmpty);
    r.dispose();
  });

  test('a PLS gives its first stream', () async {
    final r = resolver(
      (_) async => http.Response(
        '[playlist]\nFile1=https://s.test/a\nFile2=https://s.test/b\n',
        200,
      ),
    );
    expect(await r.resolve('https://s.test/p.pls'), 'https://s.test/a');
    r.dispose();
  });

  test('a playlist that names another playlist is followed', () async {
    final r = resolver((request) async {
      if (request.url.path == '/outer.m3u') {
        return http.Response('https://s.test/inner.pls\n', 200);
      }
      return http.Response('[playlist]\nFile1=https://s.test/live\n', 200);
    });
    expect(await r.resolve('https://s.test/outer.m3u'), 'https://s.test/live');
    r.dispose();
  });

  test('playlists that only name playlists stop after maxHops', () async {
    var fetched = 0;
    final r = resolver((_) async {
      fetched++;
      return http.Response('https://s.test/again.m3u\n', 200);
    });
    await expectLater(
      r.resolve('https://s.test/loop.m3u'),
      throwsA(isA<FormatException>()),
    );
    expect(fetched, 4);
    r.dispose();
  });

  test('a playlist that names no stream is a FormatException', () async {
    final r = resolver((_) async => http.Response('#EXTM3U\n', 200));
    await expectLater(
      r.resolve('https://s.test/p.m3u'),
      throwsA(isA<FormatException>()),
    );
    r.dispose();
  });

  test('a playlist answered with an error status fails', () async {
    final r = resolver((_) async => http.Response('nope', 404));
    await expectLater(
      r.resolve('https://s.test/p.m3u'),
      throwsA(isA<http.ClientException>()),
    );
    r.dispose();
  });

  test('a playlist URL that serves audio is the stream itself', () async {
    final r = resolver(
      (_) async =>
          http.Response('audio', 200, headers: {'content-type': 'audio/aacp'}),
    );
    expect(await r.resolve('https://s.test/p.m3u'), 'https://s.test/p.m3u');
    r.dispose();
  });

  test('audio/x-mpegurl is a playlist, not audio', () async {
    final r = resolver(
      (_) async => http.Response(
        'https://s.test/live\n',
        200,
        headers: {'content-type': 'audio/x-mpegurl'},
      ),
    );
    expect(await r.resolve('https://s.test/p.m3u'), 'https://s.test/live');
    r.dispose();
  });

  test('only maxBytes of a playlist are read', () async {
    // The stream is named past the cap: it is not found.
    final body = '${'#' * 200}\nhttps://s.test/late\n';
    final r = resolver((_) async => http.Response(body, 200), maxBytes: 100);
    await expectLater(
      r.resolve('https://s.test/p.m3u'),
      throwsA(isA<FormatException>()),
    );
    r.dispose();
  });
}
