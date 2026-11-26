import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_page_finder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _agent = 'BlackholeCast/0.1.0';
const _link =
    '<link rel="alternate" type="application/rss+xml" href="/feed.xml">';

String _fixture(String name) =>
    File('test/fixtures/pages/$name').readAsStringSync();

class _Server {
  _Server(
    http.StreamedResponse Function(http.BaseRequest, Stream<List<int>>) reply,
  ) {
    client = MockClient.streaming((request, _) async {
      requests.add(request);
      return reply(request, const Stream.empty());
    });
  }

  late final MockClient client;
  final requests = <http.BaseRequest>[];
}

http.StreamedResponse _ok(
  http.BaseRequest request,
  String body, {
  int status = 200,
  Map<String, String> headers = const {},
}) => http.StreamedResponse(
  Stream.value(utf8.encode(body)),
  status,
  headers: headers,
  request: request,
);

FeedPageFinder _finder(http.Client client, {int maxBytes = 2 * 1024 * 1024}) =>
    FeedPageFinder(client: client, userAgent: _agent, maxBytes: maxBytes);

void main() {
  test('a known iVoox podcast page is answered without any request', () async {
    final server = _Server((r, _) => _ok(r, ''));
    final feeds = await _finder(server.client)
        .find(Uri.parse('https://www.ivoox.com/en/p_sq_f11277629_1.html'));
    expect(feeds, [
      Uri.parse('https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml'),
    ]);
    expect(server.requests, isEmpty);
  });

  test('an iVoox episode page is fetched and gives its own podcast', () async {
    final server = _Server((r, _) => _ok(r, _fixture('ivoox_episode.html')));
    final feeds = await _finder(server.client).find(
      Uri.parse('https://www.ivoox.com/e-362-audios-mp3_rf_183353233_1.html'),
    );
    expect(feeds, [
      Uri.parse('https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml'),
    ]);
    expect(server.requests, hasLength(1));
  });

  test(
    'sends only the User-Agent: no cookies, no credentials, no userinfo',
    () async {
      final server = _Server((r, _) => _ok(r, '<html></html>'));
      await _finder(server.client)
          .find(Uri.parse('https://user:secret@blog.example.org/post?a=1'));
      final request = server.requests.single;
      expect(request.url, Uri.parse('https://blog.example.org/post?a=1'));
      expect(request.headers['User-Agent'], _agent);
      expect(
        request.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(
        request.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
    },
  );

  test(
    'relative hrefs resolve against the final URL after redirects',
    () async {
      final server = _Server((r, _) {
        if (r.url.host == 'short.example') {
          return _ok(
            r,
            '',
            status: 301,
            headers: {'location': 'http://blog.example.org/a/b'},
          );
        }
        return _ok(r, _link);
      });
      final feeds = await _finder(server.client)
          .find(Uri.parse('https://short.example/x'));
      expect(feeds, [Uri.parse('http://blog.example.org/feed.xml')]);
    },
  );

  test('a page with no feed gives an empty list', () async {
    final server = _Server((r, _) => _ok(r, '<html><body>hi</body></html>'));
    expect(
      await _finder(server.client).find(Uri.parse('https://a.example/')),
      isEmpty,
    );
  });

  test('reads at most the limit and stops the transfer', () async {
    var cancelled = false;
    final controller = StreamController<List<int>>(
      onCancel: () => cancelled = true,
    );
    final server = _Server(
      (r, _) => http.StreamedResponse(controller.stream, 200, request: r),
    );
    final result = _finder(
      server.client,
      maxBytes: 100,
    ).find(Uri.parse('https://a.example/'));
    controller.add(utf8.encode('<p>${'x' * 60}</p>'));
    controller.add(utf8.encode('${' ' * 60}$_link'));
    expect(await result, isEmpty); // the link starts after byte 100
    expect(cancelled, isTrue);
  });

  test('a link inside the limit is found', () async {
    final server = _Server((r, _) => _ok(r, '$_link${' ' * 5000}'));
    expect(
      await _finder(
        server.client,
        maxBytes: 100,
      ).find(Uri.parse('https://a.example/')),
      [Uri.parse('https://a.example/feed.xml')],
    );
  });

  test('refuses non-http(s) URLs and redirects to them', () async {
    final server = _Server(
      (r, _) =>
          _ok(r, '', status: 302, headers: {'location': 'file:///etc/passwd'}),
    );
    final finder = _finder(server.client);
    await expectLater(
      finder.find(Uri.parse('ftp://a.example/x')),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.invalidUrl,
        ),
      ),
    );
    await expectLater(
      finder.find(Uri.parse('https://a.example/x')),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.invalidUrl,
        ),
      ),
    );
  });

  test('stops after too many redirects', () async {
    final server = _Server(
      (r, _) => _ok(r, '', status: 302, headers: {'location': '/again'}),
    );
    await expectLater(
      _finder(server.client).find(Uri.parse('https://a.example/')),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.tooManyRedirects,
        ),
      ),
    );
    expect(server.requests, hasLength(6));
  });

  test('maps HTTP errors and network failures', () async {
    final notFound = _Server((r, _) => _ok(r, '', status: 404));
    await expectLater(
      _finder(notFound.client).find(Uri.parse('https://a.example/')),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.notFound,
        ),
      ),
    );
    final down = MockClient.streaming(
      (r, _) async => throw http.ClientException('boom with https://secret'),
    );
    await expectLater(
      _finder(down).find(Uri.parse('https://a.example/')),
      throwsA(
        isA<FeedFetchException>()
            .having((e) => e.kind, 'kind', FeedFetchErrorKind.network)
            .having((e) => e.message, 'message', isNot(contains('secret'))),
      ),
    );
  });
}
