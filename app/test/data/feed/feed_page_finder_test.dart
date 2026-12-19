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
  test(
    'a known iVoox podcast page without a webFeed gives the iVoox feed',
    () async {
      final server = _Server((r, _) => _ok(r, ''));
      final feeds = await _finder(server.client)
          .find(Uri.parse('https://www.ivoox.com/en/p_sq_f11277629_1.html'));
      expect(feeds, [
        Uri.parse('https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml'),
      ]);
      expect(server.requests, hasLength(1));
    },
  );

  test('an iVoox episode page is fetched and gives its own podcast', () async {
    final server = _Server((r, _) => _ok(r, _fixture('ivoox_episode.html')));
    final feeds = await _finder(server.client).find(
      Uri.parse('https://www.ivoox.com/e-362-audios-mp3_rf_183353233_1.html'),
    );
    expect(feeds, [
      Uri.parse('https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml'),
    ]);
    expect(server.requests, hasLength(2));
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

  group('iVoox mirrors resolve to the page webFeed (S6)', () {
    final ivooxFeed = Uri.parse(
      'https://feeds.ivoox.com/feed_fg_f1169241_filtro_1.xml',
    );
    final external = Uri.parse(
      'https://example.com/d/playlist/abc/podcast.rss',
    );
    final page = Uri.parse(
      'https://www.ivoox.com/podcast-example-show_sq_f1169241_1.html',
    );
    final byId = Uri.parse('https://www.ivoox.com/podcast_sq_f1169241_1.html');

    _Server pageServer(String fixture) =>
        _Server((r, _) => _ok(r, _fixture(fixture)));

    test('an iVoox webFeed does not mask a later external webFeed', () async {
      final server = _Server(
        (r, _) => _ok(
          r,
          '<script type="application/ld+json">{"webFeed":"$ivooxFeed"}</script>'
          '<script type="application/ld+json">{"webFeed":"$external"}</script>',
        ),
      );
      expect(await _finder(server.client).resolveIvoox(ivooxFeed), external);
    });

    test('a pasted page link finds the external webFeed', () async {
      final server = pageServer('ivoox_podcast_webfeed.html');
      expect(await _finder(server.client).find(page), [external]);
      expect(server.requests.single.url, byId);
    });

    test('a feed_fg URL resolves to the external webFeed', () async {
      final server = pageServer('ivoox_podcast_webfeed.html');
      expect(await _finder(server.client).resolveIvoox(ivooxFeed), external);
      expect(server.requests.single.url, byId);
    });

    test('an iVoox episode page ends on the external webFeed', () async {
      final server = _Server(
        (r, _) => r.url.path.contains('_rf_')
            ? _ok(r, _fixture('ivoox_episode.html'))
            : _ok(r, _fixture('ivoox_podcast_webfeed.html')),
      );
      final feeds = await _finder(server.client).find(
        Uri.parse('https://www.ivoox.com/e-362-audios-mp3_rf_183353233_1.html'),
      );
      expect(feeds, [external]);
    });

    test('no webFeed keeps the iVoox feed', () async {
      final server = pageServer('ivoox_podcast_no_webfeed.html');
      expect(await _finder(server.client).find(page), [ivooxFeed]);
      expect(await _finder(server.client).resolveIvoox(ivooxFeed), ivooxFeed);
    });

    test('an iVoox webFeed keeps the iVoox feed', () async {
      final server = pageServer('ivoox_podcast_ivoox_webfeed.html');
      expect(await _finder(server.client).resolveIvoox(ivooxFeed), ivooxFeed);
    });

    test('a failed fetch keeps the iVoox feed', () async {
      final server = _Server((r, _) => _ok(r, 'x', status: 500));
      expect(await _finder(server.client).find(page), [ivooxFeed]);
      expect(await _finder(server.client).resolveIvoox(ivooxFeed), ivooxFeed);
      final down = MockClient((_) async => throw http.ClientException('down'));
      expect(await _finder(down).resolveIvoox(ivooxFeed), ivooxFeed);
    });

    test('a slow page keeps the iVoox feed after the short timeout', () async {
      final slow = MockClient.streaming(
        (r, _) => Completer<http.StreamedResponse>().future,
      );
      final finder = FeedPageFinder(
        client: slow,
        userAgent: _agent,
        resolveTimeout: const Duration(milliseconds: 20),
      );
      expect(await finder.resolveIvoox(ivooxFeed), ivooxFeed);
    });

    test('other URLs are returned without any request', () async {
      final server = pageServer('ivoox_podcast_webfeed.html');
      final other = Uri.parse('https://example.org/feed.xml');
      expect(await _finder(server.client).resolveIvoox(other), other);
      expect(server.requests, isEmpty);
    });
  });
}
