import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _agent = 'BlackholeCast/0.1.0';

class _Reply {
  _Reply(
    this.status, {
    this.headers = const {},
    this.body = const [],
    this.stream,
    this.contentLength,
  });

  factory _Reply.redirect(int status, String location) =>
      _Reply(status, headers: {'location': location});

  final int status;
  final Map<String, String> headers;
  final List<int> body;
  final Stream<List<int>>? stream;
  final int? contentLength;
}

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

  CompanionHttp http_({
    Duration timeout = const Duration(seconds: 15),
    int maxRedirects = 5,
  }) => CompanionHttp(
    client: client,
    userAgent: _agent,
    timeout: timeout,
    maxRedirects: maxRedirects,
  );
}

final _feed = Uri.parse('https://feed.example.com/rss');
final _url = Uri.parse('https://feed.example.com/chapters.json');
final _auth = CompanionAuth(origin: _feed, header: 'Basic c2VjcmV0');

void main() {
  test('gets a 200 body with the app User-Agent and no credentials', () async {
    final fake = _Fake((_) => _Reply(200, body: utf8.encode('{}')));
    final response = await fake.http_().get(_url, maxBytes: 100);
    expect(response!.status, 200);
    expect(utf8.decode(response.bytes), '{}');
    final request = fake.requests.single;
    expect(request.url, _url);
    expect(request.method, 'GET');
    expect(request.headers['User-Agent'], _agent);
    expect(request.headers.containsKey('Authorization'), isFalse);
    expect(request.headers.containsKey('Range'), isFalse);
    expect(request.followRedirects, isFalse);
  });

  test('only the accepted statuses give a response', () async {
    for (final status in [204, 206, 304, 400, 404, 500]) {
      final fake = _Fake((_) => _Reply(status, body: [1, 2, 3]));
      expect(
        await fake.http_().get(_url, maxBytes: 100),
        isNull,
        reason: '$status',
      );
    }
    final partial = _Fake((_) => _Reply(206, body: [1, 2, 3]));
    final response = await partial.http_().get(
      _url,
      maxBytes: 100,
      accept: const {206},
    );
    expect(response!.status, 206);
  });

  test('sends the Range header when asked and exposes the headers', () async {
    final fake = _Fake(
      (_) => _Reply(
        206,
        headers: {'content-range': 'bytes 0-2/10'},
        body: [1, 2, 3],
      ),
    );
    final response = await fake.http_().get(
      _url,
      maxBytes: 100,
      accept: const {206},
      range: 'bytes=0-1048575',
    );
    expect(fake.requests.single.headers['Range'], 'bytes=0-1048575');
    expect(response!.headers['content-range'], 'bytes 0-2/10');
  });

  test('only http and https, with a host and without userinfo', () async {
    final fake = _Fake((_) => _Reply(200, body: [1]));
    final http_ = fake.http_();
    for (final url in [
      'ftp://feed.example.com/a',
      'file:///etc/passwd',
      'https:///nohost',
      '/relative',
      'https://user:pw@feed.example.com/a.json',
    ]) {
      expect(
        await http_.get(Uri.parse(url), maxBytes: 100),
        isNull,
        reason: url,
      );
    }
    expect(fake.requests, isEmpty);
  });

  test('a body over the cap gives nothing, declared or streamed', () async {
    final declared = _Fake((_) => _Reply(200, body: [1], contentLength: 101));
    expect(await declared.http_().get(_url, maxBytes: 100), isNull);

    final streamed = _Fake(
      (_) => _Reply(
        200,
        stream: Stream.fromIterable([List.filled(60, 1), List.filled(60, 1)]),
      ),
    );
    expect(await streamed.http_().get(_url, maxBytes: 100), isNull);

    final exact = _Fake((_) => _Reply(200, body: List.filled(100, 1)));
    expect(
      (await exact.http_().get(_url, maxBytes: 100))!.bytes,
      hasLength(100),
    );
  });

  test('a stream that fails gives nothing', () async {
    final fake = _Fake(
      (_) => _Reply(200, stream: Stream.error(http.ClientException('boom'))),
    );
    expect(await fake.http_().get(_url, maxBytes: 100), isNull);
    final broken = _Fake((_) => throw http.ClientException('down'));
    expect(await broken.http_().get(_url, maxBytes: 100), isNull);
  });

  test('gives up after the timeout and stops reading', () async {
    final controller = StreamController<List<int>>();
    var cancelled = false;
    controller.onCancel = () => cancelled = true;
    final fake = _Fake((_) => _Reply(200, stream: controller.stream));
    final response = await fake
        .http_(timeout: const Duration(milliseconds: 50))
        .get(_url, maxBytes: 100);
    expect(response, isNull);
    expect(cancelled, isTrue);
  });

  test('follows redirects up to the limit', () async {
    final ok = _Fake((request) {
      return switch (request.url.path) {
        '/a' => _Reply.redirect(301, '/b'),
        '/b' => _Reply.redirect(302, 'https://cdn.example.net/c.json'),
        _ => _Reply(200, body: [7]),
      };
    });
    final response = await ok.http_().get(
      Uri.parse('https://feed.example.com/a'),
      maxBytes: 100,
    );
    expect(response!.bytes, [7]);
    expect(ok.requests.map((r) => r.url.toString()), [
      'https://feed.example.com/a',
      'https://feed.example.com/b',
      'https://cdn.example.net/c.json',
    ]);
    expect(ok.requests.every((r) => r.headers['User-Agent'] == _agent), isTrue);

    final loop = _Fake((_) => _Reply.redirect(302, '/again'));
    expect(await loop.http_(maxRedirects: 3).get(_url, maxBytes: 100), isNull);
    expect(loop.requests, hasLength(4));
  });

  test('a redirect without Location or to another scheme stops', () async {
    final none = _Fake((_) => _Reply(302));
    expect(await none.http_().get(_url, maxBytes: 100), isNull);
    final other = _Fake((_) => _Reply.redirect(302, 'ftp://x.example/a'));
    expect(await other.http_().get(_url, maxBytes: 100), isNull);
    expect(other.requests, hasLength(1));
    final data = _Fake((_) => _Reply.redirect(302, 'javascript:alert(1)'));
    expect(await data.http_().get(_url, maxBytes: 100), isNull);
  });

  test(
    'port-only redirect strips login permanently; exact cap succeeds',
    () async {
      const cap = 1024 * 1024;
      final chunk = Uint8List(cap ~/ 2);
      final fake = _Fake(
        (r) => switch (r.url.path) {
          '/chapters.json' => _Reply.redirect(
            302,
            'https://feed.example.com:8443/off',
          ),
          '/off' => _Reply.redirect(302, 'https://feed.example.com/back'),
          _ => _Reply(200, stream: Stream.fromIterable([chunk, chunk])),
        },
      );
      expect(
        (await fake.http_().get(_url, maxBytes: cap, auth: _auth))!.bytes,
        hasLength(cap),
      );
      expect(fake.requests.map((r) => r.headers['Authorization']), [
        _auth.header,
        null,
        null,
      ]);
    },
  );

  test('unknown-length 1 MiB plus one byte cancels the stream', () async {
    const cap = 1024 * 1024;
    final stop = Completer<void>();
    final stream = StreamController<List<int>>(onCancel: stop.complete);
    final fake = _Fake((_) => _Reply(200, stream: stream.stream));
    final read = fake.http_().get(_url, maxBytes: cap);
    stream.add(Uint8List(cap));
    stream.add([1]);
    expect(await read, isNull);
    await stop.future.timeout(const Duration(seconds: 1));
    await stream.close();
  });

  test('deadline aborts a request that has not returned headers', () async {
    final headers = Completer<_Reply>();
    final fake = _Fake((_) => headers.future);
    try {
      expect(
        await fake
            .http_(timeout: const Duration(milliseconds: 50))
            .get(_url, maxBytes: 1),
        isNull,
      );
      final request = fake.requests.single;
      expect(request, isA<http.Abortable>());
      await (request as http.Abortable).abortTrigger!.timeout(
        const Duration(seconds: 1),
      );
    } finally {
      headers.complete(_Reply(200));
    }
  });

  test('one abort future per chain, never shared with another fetch', () async {
    final slow = Completer<_Reply>();
    final fake = _Fake(
      (r) => r.url.path == '/slow.json'
          ? slow.future
          : Future.value(_Reply(200, body: [1])),
    );
    final client = fake.http_(timeout: const Duration(milliseconds: 80));
    try {
      final first = client.get(
        Uri.parse('https://feed.example.com/slow.json'),
        maxBytes: 10,
      );
      final second = await client.get(
        Uri.parse('https://feed.example.com/fast.json'),
        maxBytes: 10,
      );
      expect(second!.bytes, [1]);
      expect(await first, isNull);
      final a = fake.requests[0] as http.Abortable;
      final b = fake.requests[1] as http.Abortable;
      expect(identical(a.abortTrigger, b.abortTrigger), isFalse);
      var bAborted = false;
      unawaited(b.abortTrigger!.then((_) => bAborted = true));
      await a.abortTrigger!.timeout(const Duration(seconds: 1));
      await pumpEventQueue();
      expect(bAborted, isFalse, reason: 'the deadline of one fetch only');
    } finally {
      slow.complete(_Reply(200));
    }
  });

  test('the deadline covers every redirect hop', () async {
    final slow = Completer<_Reply>();
    final fake = _Fake(
      (r) => r.url.path == '/chapters.json'
          ? _Reply.redirect(302, '/next')
          : slow.future,
    );
    try {
      expect(
        await fake
            .http_(timeout: const Duration(milliseconds: 80))
            .get(_url, maxBytes: 1),
        isNull,
      );
      expect(fake.requests, hasLength(2));
      for (final request in fake.requests) {
        expect(request, isA<http.Abortable>());
        await (request as http.Abortable).abortTrigger!.timeout(
          const Duration(seconds: 1),
        );
      }
    } finally {
      slow.complete(_Reply(200));
    }
  });

  group('credentials', () {
    test('are sent to the origin they are for', () async {
      final fake = _Fake((_) => _Reply(200, body: [1]));
      await fake.http_().get(_url, maxBytes: 100, auth: _auth);
      expect(fake.requests.single.headers['Authorization'], 'Basic c2VjcmV0');
    });

    test('are never sent to another host, scheme or port', () async {
      for (final other in [
        'https://other.example.com/c.json',
        'http://feed.example.com/c.json',
        'https://feed.example.com:8443/c.json',
        'https://sub.feed.example.com/c.json',
      ]) {
        final fake = _Fake((_) => _Reply(200, body: [1]));
        await fake.http_().get(Uri.parse(other), maxBytes: 100, auth: _auth);
        expect(
          fake.requests.single.headers.containsKey('Authorization'),
          isFalse,
          reason: other,
        );
      }
    });

    test('the origin comparison ignores case and the default port', () async {
      final fake = _Fake((_) => _Reply(200, body: [1]));
      await fake.http_().get(
        Uri.parse('https://FEED.example.com:443/c.json'),
        maxBytes: 100,
        auth: _auth,
      );
      expect(fake.requests.single.headers['Authorization'], 'Basic c2VjcmV0');
    });

    test(
      'are dropped on a redirect to another origin and stay dropped',
      () async {
        final fake = _Fake((request) {
          return switch (request.url.host) {
            'feed.example.com' when request.url.path == '/chapters.json' =>
              _Reply.redirect(302, 'https://cdn.example.net/x'),
            'cdn.example.net' => _Reply.redirect(
              302,
              'https://feed.example.com/back',
            ),
            _ => _Reply(200, body: [1]),
          };
        });
        await fake.http_().get(_url, maxBytes: 100, auth: _auth);
        expect(fake.requests, hasLength(3));
        expect(fake.requests[0].headers['Authorization'], 'Basic c2VjcmV0');
        expect(fake.requests[1].headers.containsKey('Authorization'), isFalse);
        // Coming back never re-sends them: once left, the chain is not theirs.
        expect(fake.requests[2].headers.containsKey('Authorization'), isFalse);
      },
    );

    test('survive a redirect inside the same origin', () async {
      final fake = _Fake((request) {
        return request.url.path == '/chapters.json'
            ? _Reply.redirect(302, '/moved.json')
            : _Reply(200, body: [1]);
      });
      await fake.http_().get(_url, maxBytes: 100, auth: _auth);
      expect(fake.requests[1].headers['Authorization'], 'Basic c2VjcmV0');
    });
  });
}
