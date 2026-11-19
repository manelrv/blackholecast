import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _agent = 'BlackholeCast/0.1.0';
final _url = Uri.parse('https://orbit.example.com/feed.xml');

const _rss =
    '<rss version="2.0"><channel><title>Orbit Notes</title></channel></rss>';

String _basic(String userAndPassword) =>
    'Basic ${base64.encode(utf8.encode(userAndPassword))}';

/// A reply of the fake server.
class _Reply {
  _Reply(
    this.status, {
    this.headers = const {},
    List<int>? body,
    this.stream,
    this.contentLength,
  }) : body = body ?? const [];

  factory _Reply.ok(String xml, {Map<String, String> headers = const {}}) =>
      _Reply(200, body: utf8.encode(xml), headers: headers);

  factory _Reply.redirect(int status, String location) =>
      _Reply(status, headers: {'location': location});

  final int status;
  final Map<String, String> headers;
  final List<int> body;
  final Stream<List<int>>? stream;
  final int? contentLength;
}

/// Fake server: records every request and answers with [handler].
class _Fake {
  _Fake(FutureOr<_Reply> Function(http.BaseRequest request) handler) {
    client = MockClient.streaming((request, _) async {
      requests.add(request);
      final reply = await handler(request);
      return http.StreamedResponse(
        reply.stream ?? Stream.value(reply.body),
        reply.status,
        contentLength: reply.contentLength,
        headers: reply.headers,
        request: request,
      );
    });
  }

  late final MockClient client;
  final requests = <http.BaseRequest>[];

  FeedFetcher fetcher({
    Duration timeout = const Duration(seconds: 30),
    int maxBytes = 20 * 1024 * 1024,
    int maxRedirects = 5,
  }) => FeedFetcher(
    client: client,
    userAgent: _agent,
    timeout: timeout,
    maxBytes: maxBytes,
    maxRedirects: maxRedirects,
  );
}

/// Server that sends [replies] in order, one per request.
_Fake _sequence(List<_Reply> replies) {
  var i = 0;
  return _Fake((_) => replies[i++]);
}

Future<FeedFetchException> _failure(Future<FeedFetchResult> call) async {
  try {
    await call;
  } on FeedFetchException catch (e) {
    return e;
  }
  fail('expected a FeedFetchException');
}

void main() {
  group('malformed userinfo', () {
    test('is a fixed invalidUrl error and sends nothing', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      final e = await _failure(
        fake.fetcher().fetch(
          Uri.parse('https://us%FFer:pw@orbit.example.com/f'),
        ),
      );
      expect(e.kind, FeedFetchErrorKind.invalidUrl);
      expect(e.toString(), isNot(contains('us%FF')));
      expect(fake.requests, isEmpty);
    });
  });

  group('body hash', () {
    test('is the SHA-256 hex of the raw body bytes', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      expect(result.bodyHash, sha256.convert(utf8.encode(_rss)).toString());
    });

    test('differs when the body differs', () async {
      final a = await _Fake((_) => _Reply.ok(_rss)).fetcher().fetch(_url);
      final b = await _Fake((_) => _Reply.ok('$_rss ')).fetcher().fetch(_url);
      expect((a as FeedUpdated).bodyHash, isNot((b as FeedUpdated).bodyHash));
    });
  });

  group('S4 user agent', () {
    test('is sent on every hop', () async {
      final fake = _sequence([
        _Reply.redirect(302, '/b'),
        _Reply.redirect(302, '/c'),
        _Reply.ok(_rss),
      ]);
      await fake.fetcher().fetch(_url);
      expect(fake.requests, hasLength(3));
      for (final r in fake.requests) {
        expect(r.headers['User-Agent'], _agent);
      }
    });
  });

  group('S5 scheme', () {
    for (final raw in ['ftp://example.com/feed.xml', 'file:///tmp/feed.xml']) {
      test('$raw is invalidUrl without any request', () async {
        final fake = _Fake((_) => _Reply.ok(_rss));
        final e = await _failure(fake.fetcher().fetch(Uri.parse(raw)));
        expect(e.kind, FeedFetchErrorKind.invalidUrl);
        expect(fake.requests, isEmpty);
      });
    }

    test('http is accepted', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      final result = await fake.fetcher().fetch(
        Uri.parse('http://orbit.example.com/feed.xml'),
      );
      expect(result, isA<FeedUpdated>());
    });
  });

  group('S6 basic auth', () {
    test('no credentials sends no Authorization', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      await fake.fetcher().fetch(_url);
      expect(fake.requests.single.headers.containsKey('Authorization'), false);
    });

    test('credentials become a Basic header', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      await fake.fetcher().fetch(
        _url,
        credentials: const FeedCredentials(
          username: 'ada',
          password: 's3:cret',
        ),
      );
      expect(
        fake.requests.single.headers['Authorization'],
        _basic('ada:s3:cret'),
      );
    });

    test(
      'URL userinfo becomes the header and leaves the request URL',
      () async {
        final fake = _Fake((_) => _Reply.ok(_rss));
        final result = await fake.fetcher().fetch(
          Uri.parse('https://ada:p%40ss@orbit.example.com:8443/feed.xml?x=1'),
        );
        final request = fake.requests.single;
        expect(request.headers['Authorization'], _basic('ada:p@ss'));
        expect(
          request.url,
          Uri.parse('https://orbit.example.com:8443/feed.xml?x=1'),
        );
        expect(request.url.userInfo, isEmpty);
        expect(
          (result as FeedUpdated).podcast.feedUrl,
          Uri.parse('https://orbit.example.com:8443/feed.xml?x=1'),
        );
      },
    );

    test('explicit credentials win over URL userinfo', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      await fake.fetcher().fetch(
        Uri.parse('https://urluser:urlpass@orbit.example.com/feed.xml'),
        credentials: const FeedCredentials(username: 'ada', password: 'pw'),
      );
      expect(fake.requests.single.headers['Authorization'], _basic('ada:pw'));
      expect(fake.requests.single.url.userInfo, isEmpty);
    });

    test('token query is sent unchanged', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      final url = Uri.parse(
        'https://orbit.example.com/feed.xml?token=abc%20123',
      );
      final result = await fake.fetcher().fetch(url);
      expect(fake.requests.single.url, url);
      expect(fake.requests.single.headers.containsKey('Authorization'), false);
      expect((result as FeedUpdated).podcast.feedUrl, url);
    });
  });

  group('S7 redirects', () {
    const credentials = FeedCredentials(username: 'ada', password: 'pw');

    Future<_Fake> run(String location, {Uri? from}) async {
      final fake = _sequence([_Reply.redirect(302, location), _Reply.ok(_rss)]);
      await fake.fetcher().fetch(from ?? _url, credentials: credentials);
      return fake;
    }

    test('same origin keeps Authorization', () async {
      final fake = await run('/other/feed.xml');
      expect(
        fake.requests[1].url,
        Uri.parse('https://orbit.example.com/other/feed.xml'),
      );
      expect(fake.requests[1].headers['Authorization'], _basic('ada:pw'));
    });

    test('different host drops Authorization', () async {
      final fake = await run('https://cdn.example.net/feed.xml');
      expect(fake.requests[0].headers['Authorization'], _basic('ada:pw'));
      expect(fake.requests[1].headers.containsKey('Authorization'), false);
      expect(fake.requests[1].headers['User-Agent'], _agent);
    });

    test('different port drops Authorization', () async {
      final fake = await run('https://orbit.example.com:8443/feed.xml');
      expect(fake.requests[1].headers.containsKey('Authorization'), false);
    });

    test(
      'protocol-relative Location to another host drops Authorization',
      () async {
        final fake = await run('//other.example.com/feed');
        expect(
          fake.requests[1].url,
          Uri.parse('https://other.example.com/feed'),
        );
        expect(fake.requests[1].headers.containsKey('Authorization'), false);
      },
    );

    test('host case and explicit default port keep Authorization', () async {
      final fake = await run(
        'https://EXAMPLE.com:443/x',
        from: Uri.parse('https://example.com/feed'),
      );
      expect(fake.requests[1].headers['Authorization'], _basic('ada:pw'));
    });

    test('https to http drops Authorization', () async {
      final fake = await run('http://orbit.example.com/feed.xml');
      expect(fake.requests[1].url.scheme, 'http');
      expect(fake.requests[1].headers.containsKey('Authorization'), false);
    });

    test(
      'Authorization is not restored when returning to the origin',
      () async {
        final fake = _sequence([
          _Reply.redirect(302, 'https://cdn.example.net/a'),
          _Reply.redirect(302, 'https://orbit.example.com/b'),
          _Reply.ok(_rss),
        ]);
        await fake.fetcher().fetch(_url, credentials: credentials);
        expect(fake.requests[2].headers.containsKey('Authorization'), false);
      },
    );

    test(
      'redirect to ftp is invalidUrl and makes no further request',
      () async {
        final fake = _sequence([
          _Reply.redirect(302, 'ftp://orbit.example.com/f'),
        ]);
        final e = await _failure(fake.fetcher().fetch(_url));
        expect(e.kind, FeedFetchErrorKind.invalidUrl);
        expect(fake.requests, hasLength(1));
      },
    );

    test('userinfo in a Location is stripped and not used', () async {
      final fake = await run('https://x:y@orbit.example.com/b');
      expect(fake.requests[1].url.userInfo, isEmpty);
      expect(fake.requests[1].headers['Authorization'], _basic('ada:pw'));
    });

    test('exactly maxRedirects redirects succeed', () async {
      final fake = _sequence([
        _Reply.redirect(302, '/1'),
        _Reply.redirect(302, '/2'),
        _Reply.ok(_rss),
      ]);
      final result = await fake.fetcher(maxRedirects: 2).fetch(_url);
      expect(result, isA<FeedUpdated>());
      expect(fake.requests, hasLength(3));
    });

    test('one more than maxRedirects is tooManyRedirects', () async {
      final fake = _sequence([
        _Reply.redirect(302, '/1'),
        _Reply.redirect(302, '/2'),
        _Reply.redirect(302, '/3'),
        _Reply.ok(_rss),
      ]);
      final e = await _failure(fake.fetcher(maxRedirects: 2).fetch(_url));
      expect(e.kind, FeedFetchErrorKind.tooManyRedirects);
      expect(fake.requests, hasLength(3));
    });

    test('movedTo is the final URL when all hops are 301/308', () async {
      final fake = _sequence([
        _Reply.redirect(301, '/new'),
        _Reply.redirect(308, 'https://new.example.org/feed.xml'),
        _Reply.ok(_rss),
      ]);
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      expect(result.movedTo, Uri.parse('https://new.example.org/feed.xml'));
      expect(result.podcast.feedUrl, _url);
    });

    test('movedTo is null when any hop is temporary', () async {
      final fake = _sequence([
        _Reply.redirect(301, '/a'),
        _Reply.redirect(302, '/b'),
        _Reply.ok(_rss),
      ]);
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      expect(result.movedTo, isNull);
    });

    test('movedTo is null without redirects', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      expect(result.movedTo, isNull);
    });

    test('requests are sent with followRedirects disabled', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      await fake.fetcher().fetch(_url);
      expect((fake.requests.single as http.Request).followRedirects, false);
    });
  });

  group('S8 conditional GET', () {
    test('sends If-None-Match and If-Modified-Since', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      await fake.fetcher().fetch(
        _url,
        validators: const FeedValidators(
          etag: '"v1"',
          lastModified: 'Wed, 21 Oct 2015 07:28:00 GMT',
        ),
      );
      final headers = fake.requests.single.headers;
      expect(headers['If-None-Match'], '"v1"');
      expect(headers['If-Modified-Since'], 'Wed, 21 Oct 2015 07:28:00 GMT');
    });

    test('sends no conditional headers without validators', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      await fake.fetcher().fetch(_url);
      final headers = fake.requests.single.headers;
      expect(headers.containsKey('If-None-Match'), false);
      expect(headers.containsKey('If-Modified-Since'), false);
    });

    test('304 is FeedNotModified', () async {
      final fake = _Fake((_) => _Reply(304));
      final result = await fake.fetcher().fetch(
        _url,
        validators: const FeedValidators(etag: '"v1"'),
      );
      expect(result, isA<FeedNotModified>());
    });

    test('response validators are returned', () async {
      final fake = _Fake(
        (_) => _Reply.ok(
          _rss,
          headers: {
            'etag': '"v2"',
            'last-modified': 'Thu, 22 Oct 2015 07:28:00 GMT',
          },
        ),
      );
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      expect(result.validators.etag, '"v2"');
      expect(result.validators.lastModified, 'Thu, 22 Oct 2015 07:28:00 GMT');
    });

    test('absent response validators are null', () async {
      final fake = _Fake((_) => _Reply.ok(_rss));
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      expect(result.validators.etag, isNull);
      expect(result.validators.lastModified, isNull);
    });
  });

  group('S9 status mapping', () {
    const expected = {
      401: FeedFetchErrorKind.unauthorized,
      403: FeedFetchErrorKind.unauthorized,
      404: FeedFetchErrorKind.notFound,
      410: FeedFetchErrorKind.notFound,
      500: FeedFetchErrorKind.httpStatus,
      418: FeedFetchErrorKind.httpStatus,
    };
    expected.forEach((status, kind) {
      test('$status is ${kind.name}', () async {
        final fake = _Fake((_) => _Reply(status));
        final e = await _failure(fake.fetcher().fetch(_url));
        expect(e.kind, kind);
        expect(e.statusCode, status);
      });
    });
  });

  group('S10 limits and errors', () {
    String padded(int bytes) {
      const head = '<rss version="2.0"><channel><title>T</title><!--';
      const tail = '--></channel></rss>';
      return head + ' ' * (bytes - head.length - tail.length) + tail;
    }

    test('body of exactly maxBytes is accepted', () async {
      final fake = _Fake((_) => _Reply.ok(padded(1000)));
      final result = await fake.fetcher(maxBytes: 1000).fetch(_url);
      expect(result, isA<FeedUpdated>());
    });

    test('body of maxBytes + 1 is tooLarge', () async {
      final fake = _Fake((_) => _Reply.ok(padded(1001)));
      final e = await _failure(fake.fetcher(maxBytes: 1000).fetch(_url));
      expect(e.kind, FeedFetchErrorKind.tooLarge);
    });

    test('reading stops once the limit is exceeded', () async {
      var cancelled = false;
      var chunksSent = 0;
      final controller = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final fake = _Fake((_) {
        // Endless body, produced chunk by chunk.
        Future(() async {
          while (!controller.isClosed && !cancelled && chunksSent < 1000) {
            controller.add(List.filled(100, 0x20));
            chunksSent++;
            await Future<void>.delayed(Duration.zero);
          }
        });
        return _Reply(200, stream: controller.stream);
      });
      final e = await _failure(fake.fetcher(maxBytes: 250).fetch(_url));
      expect(e.kind, FeedFetchErrorKind.tooLarge);
      expect(cancelled, true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(chunksSent, lessThan(10));
    });

    test('a slow server is a timeout', () async {
      final fake = _Fake((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _Reply.ok(_rss);
      });
      final e = await _failure(
        fake.fetcher(timeout: const Duration(milliseconds: 30)).fetch(_url),
      );
      expect(e.kind, FeedFetchErrorKind.timeout);
    });

    test('the timeout covers all hops: no request after it fires', () async {
      final fake = _Fake((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return _Reply.redirect(302, '/next');
      });
      final e = await _failure(
        fake.fetcher(timeout: const Duration(milliseconds: 100)).fetch(_url),
      );
      expect(e.kind, FeedFetchErrorKind.timeout);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(fake.requests.length, lessThanOrEqualTo(2));
    });

    test('timeout cancels an active body subscription', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      controller.add(utf8.encode('<rss>'));
      final fake = _Fake((_) => _Reply(200, stream: controller.stream));
      final e = await _failure(
        fake.fetcher(timeout: const Duration(milliseconds: 20)).fetch(_url),
      );
      expect(e.kind, FeedFetchErrorKind.timeout);
      expect(cancelled, true);
    });

    test('oversized Content-Length releases the response', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final fake = _Fake(
        (_) => _Reply(200, stream: controller.stream, contentLength: 21),
      );
      final e = await _failure(fake.fetcher(maxBytes: 20).fetch(_url));
      expect(e.kind, FeedFetchErrorKind.tooLarge);
      expect(cancelled, true);
    });

    test('a response arriving after the timeout is released', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final late = Completer<_Reply>();
      final fake = _Fake((_) => late.future);
      final e = await _failure(
        fake.fetcher(timeout: const Duration(milliseconds: 20)).fetch(_url),
      );
      expect(e.kind, FeedFetchErrorKind.timeout);
      late.complete(_Reply(200, stream: controller.stream));
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, true);
    });

    test('ClientException is network', () async {
      final fake = _Fake((_) => throw http.ClientException('boom'));
      final e = await _failure(fake.fetcher().fetch(_url));
      expect(e.kind, FeedFetchErrorKind.network);
    });

    test('SocketException is network', () async {
      final fake = _Fake((_) => throw const SocketException('down'));
      final e = await _failure(fake.fetcher().fetch(_url));
      expect(e.kind, FeedFetchErrorKind.network);
    });

    test('error while reading the body is network', () async {
      final fake = _Fake(
        (_) => _Reply(
          200,
          stream: Stream<List<int>>.error(http.ClientException('reset')),
        ),
      );
      final e = await _failure(fake.fetcher().fetch(_url));
      expect(e.kind, FeedFetchErrorKind.network);
    });
  });

  group('S11 decoding', () {
    const latinXml =
        '<rss version="2.0"><channel><title>Café Ñu</title></channel></rss>';

    Future<String> titleOf(_Reply reply) async {
      final fake = _Fake((_) => reply);
      final result = await fake.fetcher().fetch(_url) as FeedUpdated;
      return result.podcast.title;
    }

    test('charset from Content-Type', () async {
      final title = await titleOf(
        _Reply(
          200,
          body: latin1.encode(latinXml),
          headers: {'content-type': 'application/rss+xml; charset=ISO-8859-1'},
        ),
      );
      expect(title, 'Café Ñu');
    });

    test('windows-1252 is read as latin1', () async {
      final title = await titleOf(
        _Reply(
          200,
          body: latin1.encode(latinXml),
          headers: {'content-type': 'text/xml; charset="windows-1252"'},
        ),
      );
      expect(title, 'Café Ñu');
    });

    test('Content-Type charset wins over the XML declaration', () async {
      final title = await titleOf(
        _Reply(
          200,
          body: utf8.encode(
            '<?xml version="1.0" encoding="ISO-8859-1"?>$latinXml',
          ),
          headers: {'content-type': 'text/xml; charset=utf-8'},
        ),
      );
      expect(title, 'Café Ñu');
    });

    test('charset from the XML declaration', () async {
      final title = await titleOf(
        _Reply(
          200,
          body: latin1.encode(
            '<?xml version="1.0" encoding="iso-8859-1"?>$latinXml',
          ),
          headers: {'content-type': 'application/rss+xml'},
        ),
      );
      expect(title, 'Café Ñu');
    });

    test('defaults to UTF-8 and handles a BOM', () async {
      final title = await titleOf(
        _Reply(200, body: [0xEF, 0xBB, 0xBF, ...utf8.encode(latinXml)]),
      );
      expect(title, 'Café Ñu');
    });

    test('malformed UTF-8 does not fail', () async {
      final title = await titleOf(
        _Reply(
          200,
          body: [
            ...utf8.encode('<rss><channel><title>A'),
            0xFF,
            ...utf8.encode('B</title></channel></rss>'),
          ],
        ),
      );
      expect(title, 'A�B');
    });
  });

  group('S12 parsing', () {
    test('parser failure is notAFeed', () async {
      final fake = _Fake((_) => _Reply.ok('<html><body/></html>'));
      final e = await _failure(fake.fetcher().fetch(_url));
      expect(e.kind, FeedFetchErrorKind.notAFeed);
      expect(e.statusCode, isNull);
    });

    test('podcast is parsed and feedUrl is the subscribed URL', () async {
      final fake = _sequence([
        _Reply.redirect(301, 'https://new.example.org/f.xml'),
        _Reply.ok(_rss),
      ]);
      final result = await fake.fetcher().fetch(
        Uri.parse('https://ada:pw@orbit.example.com/feed.xml'),
      ) as FeedUpdated;
      expect(result.podcast, isA<Podcast>());
      expect(result.podcast.title, 'Orbit Notes');
      expect(result.podcast.feedUrl, _url);
      expect(result.movedTo, Uri.parse('https://new.example.org/f.xml'));
    });
  });

  group('S13 credentials never leak', () {
    const secrets = ['hunter2', 'tok-9f3a'];

    void expectClean(FeedFetchException e) {
      for (final text in [e.message, e.toString()]) {
        for (final secret in secrets) {
          expect(text, isNot(contains(secret)));
        }
        expect(text, isNot(contains(_basic('ada:hunter2'))));
      }
    }

    test('in HTTP errors', () async {
      final fake = _Fake((_) => _Reply(401));
      final e = await _failure(
        fake.fetcher().fetch(
          Uri.parse('https://ada:hunter2@orbit.example.com/f.xml?t=tok-9f3a'),
        ),
      );
      expectClean(e);
    });

    test('in network errors that mention the URL', () async {
      final fake = _Fake(
        (r) => throw http.ClientException(
          'failed',
          Uri.parse('https://ada:hunter2@orbit.example.com/f.xml?t=tok-9f3a'),
        ),
      );
      final e = await _failure(
        fake.fetcher().fetch(
          _url,
          credentials: const FeedCredentials(
            username: 'ada',
            password: 'hunter2',
          ),
        ),
      );
      expect(e.kind, FeedFetchErrorKind.network);
      expectClean(e);
    });

    test('in invalidUrl and notAFeed errors', () async {
      var e = await _failure(
        _Fake((_) => _Reply(200)).fetcher().fetch(
          Uri.parse('ftp://ada:hunter2@orbit.example.com/f.xml?t=tok-9f3a'),
        ),
      );
      expectClean(e);
      e = await _failure(
        _Fake((_) => _Reply.ok('nope')).fetcher().fetch(
          Uri.parse('https://ada:hunter2@orbit.example.com/f.xml?t=tok-9f3a'),
        ),
      );
      expectClean(e);
    });

    test('parser diagnostics do not expose feed-controlled text', () async {
      final fake = _Fake((_) => _Reply.ok('<tok-9f3a/>'));
      final e = await _failure(
        fake.fetcher().fetch(
          Uri.parse('https://example.com/feed?token=tok-9f3a'),
        ),
      );
      expect(e.kind, FeedFetchErrorKind.notAFeed);
      expect(e.message, isNot(contains('tok-9f3a')));
      expect(e.toString(), isNot(contains('tok-9f3a')));
    });

    test('FeedCredentials.toString hides a token used as username', () {
      const credentials = FeedCredentials(username: 'tok-9f3a', password: '');
      expect(credentials.toString(), isNot(contains('tok-9f3a')));
    });

    test('FeedCredentials.toString hides the password', () {
      const credentials = FeedCredentials(username: 'ada', password: 'hunter2');
      expect(credentials.toString(), isNot(contains('hunter2')));
    });
  });
}
