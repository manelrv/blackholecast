import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/search/server_search_repository.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String body(List<Map<String, Object?>> results) =>
    jsonEncode({'results': results});

Map<String, Object?> item(String feedUrl, String title) => {
  'feedUrl': feedUrl,
  'title': title,
  'author': 'Author',
  'imageUrl': 'https://img.example.com/c.jpg',
  'description': 'About',
  'episodeCount': 12,
  'language': 'en',
};

ServerSearchRepository repo(
  MockClient client, {
  Duration timeout = const Duration(seconds: 8),
}) => ServerSearchRepository(
  baseUrl: Uri.parse('http://10.0.0.2:8080'),
  client: client,
  userAgent: 'BlackholeCast/test',
  timeout: timeout,
);

Future<SearchErrorKind> failureOf(ServerSearchRepository r) async {
  try {
    await r.search('batman');
  } on SearchException catch (e) {
    return e.kind;
  }
  fail('expected SearchException');
}

void main() {
  test(
    'sends q and limit with the app User-Agent and maps the results',
    () async {
      late http.Request seen;
      final r = repo(
        MockClient((request) async {
          seen = request;
          return http.Response(
            body([item('https://example.com/a.xml', 'Álbum ñ')]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final results = await r.search('bat man', limit: 5);

      expect(seen.method, 'GET');
      expect(seen.url.path, '/v1/search/podcasts');
      expect(seen.url.queryParameters, {'q': 'bat man', 'limit': '5'});
      expect(seen.headers['User-Agent'], 'BlackholeCast/test');
      final first = results.single;
      expect(first.feedUrl, Uri.parse('https://example.com/a.xml'));
      expect(first.title, 'Álbum ñ');
      expect(first.author, 'Author');
      expect(first.imageUrl, Uri.parse('https://img.example.com/c.jpg'));
      expect(first.description, 'About');
      expect(first.episodeCount, 12);
      expect(first.language, 'en');
      expect(first.source, SearchSource.server);
    },
  );

  test('default limit is 20 and null fields stay null', () async {
    late Uri url;
    final r = repo(
      MockClient((request) async {
        url = request.url;
        return http.Response(
          body([
            {
              'feedUrl': 'https://example.com/a.xml',
              'title': 'T',
              'author': null,
              'imageUrl': null,
              'description': null,
              'episodeCount': null,
              'language': null,
            },
          ]),
          200,
        );
      }),
    );
    final results = await r.search('x');

    expect(url.queryParameters['limit'], '20');
    expect(results.single.author, isNull);
    expect(results.single.imageUrl, isNull);
    expect(results.single.episodeCount, isNull);
  });

  test('an empty list is an empty result, not an error', () async {
    final r = repo(MockClient((_) async => http.Response(body([]), 200)));
    expect(await r.search('x'), isEmpty);
  });

  test('400 is invalidQuery', () async {
    final r = repo(
      MockClient(
        (_) async => http.Response(
          '{"error":{"code":"invalid_query","message":"bad"}}',
          400,
        ),
      ),
    );
    expect(await failureOf(r), SearchErrorKind.invalidQuery);
  });

  for (final status in [500, 502, 503]) {
    test('$status is unavailable', () async {
      final r = repo(
        MockClient(
          (_) async => http.Response(
            '{"error":{"code":"search_unavailable","message":"no"}}',
            status,
          ),
        ),
      );
      expect(await failureOf(r), SearchErrorKind.unavailable);
    });
  }

  test('429 is unavailable', () async {
    final r = repo(MockClient((_) async => http.Response('', 429)));
    expect(await failureOf(r), SearchErrorKind.unavailable);
  });

  test('a request that takes too long is a timeout', () async {
    final never = Completer<http.Response>();
    final r = repo(
      MockClient((_) => never.future),
      timeout: const Duration(milliseconds: 20),
    );
    expect(await failureOf(r), SearchErrorKind.timeout);
  });

  test('a network error is network', () async {
    expect(
      await failureOf(
        repo(MockClient((_) async => throw http.ClientException('down'))),
      ),
      SearchErrorKind.network,
    );
    expect(
      await failureOf(
        repo(MockClient((_) async => throw const SocketException('down'))),
      ),
      SearchErrorKind.network,
    );
  });

  for (final bad in [
    'not json',
    '{"results": 3}',
    '{}',
    '[]',
    '{"results":[{"title":"x"}]}',
  ]) {
    test('malformed body "$bad" is malformedResponse', () async {
      final r = repo(MockClient((_) async => http.Response(bad, 200)));
      expect(await failureOf(r), SearchErrorKind.malformedResponse);
    });
  }

  test('results with a non-http(s) feed URL are dropped', () async {
    final r = repo(
      MockClient(
        (_) async => http.Response(
          body([
            item('ftp://example.com/a.xml', 'A'),
            item('https://example.com/b.xml', 'B'),
          ]),
          200,
        ),
      ),
    );
    expect((await r.search('x')).map((e) => e.title), ['B']);
  });
}
