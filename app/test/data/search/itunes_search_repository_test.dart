import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/search/itunes_search_repository.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ItunesSearchRepository repo(
  MockClient client, {
  Duration timeout = const Duration(seconds: 8),
}) => ItunesSearchRepository(
  client: client,
  userAgent: 'BlackholeCast/test',
  timeout: timeout,
);

String payload(List<Map<String, Object?>> results) =>
    jsonEncode({'resultCount': results.length, 'results': results});

void main() {
  test('queries the iTunes Search API and maps the fields', () async {
    late http.Request seen;
    final r = repo(
      MockClient((request) async {
        seen = request;
        return http.Response.bytes(
          utf8.encode(
            payload([
              {
                'collectionName': 'Ñandú',
                'artistName': 'Ana',
                'feedUrl': 'https://example.com/feed.xml',
                'artworkUrl600': 'https://img.example.com/600.jpg',
                'artworkUrl100': 'https://img.example.com/100.jpg',
                'trackCount': 42,
                'primaryGenreName': 'News',
              },
            ]),
          ),
          200,
          headers: {'content-type': 'text/javascript; charset=utf-8'},
        );
      }),
    );
    final results = await r.search('bat man', limit: 7);

    expect(seen.url.host, 'itunes.apple.com');
    expect(seen.url.path, '/search');
    expect(seen.url.queryParameters, {
      'media': 'podcast',
      'entity': 'podcast',
      'term': 'bat man',
      'limit': '7',
    });
    expect(seen.headers['User-Agent'], 'BlackholeCast/test');
    final first = results.single;
    expect(first.title, 'Ñandú');
    expect(first.author, 'Ana');
    expect(first.feedUrl, Uri.parse('https://example.com/feed.xml'));
    expect(first.imageUrl, Uri.parse('https://img.example.com/600.jpg'));
    expect(first.episodeCount, 42);
    expect(first.description, isNull);
    expect(first.source, SearchSource.itunes);
  });

  test('falls back to artworkUrl100 when there is no 600', () async {
    final r = repo(
      MockClient(
        (_) async => http.Response(
          payload([
            {
              'collectionName': 'A',
              'feedUrl': 'https://example.com/a.xml',
              'artworkUrl100': 'https://img.example.com/100.jpg',
            },
          ]),
          200,
        ),
      ),
    );
    expect(
      (await r.search('a')).single.imageUrl,
      Uri.parse('https://img.example.com/100.jpg'),
    );
  });

  test('drops results without feedUrl or with a non-http(s) one', () async {
    final r = repo(
      MockClient(
        (_) async => http.Response(
          payload([
            {'collectionName': 'No feed'},
            {'collectionName': 'Ftp', 'feedUrl': 'ftp://example.com/a.xml'},
            {'collectionName': 'Empty', 'feedUrl': ''},
            {'collectionName': 'Ok', 'feedUrl': 'http://example.com/ok.xml'},
          ]),
          200,
        ),
      ),
    );
    expect((await r.search('a')).map((e) => e.title), ['Ok']);
  });

  test('repeated feeds are listed once, keeping the first', () async {
    final r = repo(
      MockClient(
        (_) async => http.Response(
          payload([
            {
              'collectionName': 'First',
              'trackCount': 705,
              'feedUrl': 'https://example.com/feed.xml',
            },
            {
              'collectionName': 'Second',
              'trackCount': 355,
              'feedUrl': 'HTTPS://Example.com:443/feed.xml#x',
            },
            {'collectionName': 'Other', 'feedUrl': 'https://example.com/o.xml'},
            {
              'collectionName': 'Third',
              'feedUrl': 'https://example.com/feed.xml',
            },
          ]),
          200,
        ),
      ),
    );
    final results = await r.search('a');
    expect(results.map((e) => e.title), ['First', 'Other']);
    expect(results.first.episodeCount, 705);
  });

  test('no results is an empty list', () async {
    final r = repo(MockClient((_) async => http.Response(payload([]), 200)));
    expect(await r.search('a'), isEmpty);
  });

  Future<SearchErrorKind> failure(ItunesSearchRepository r) async {
    try {
      await r.search('a');
    } on SearchException catch (e) {
      return e.kind;
    }
    fail('expected SearchException');
  }

  test('errors map to kinds', () async {
    expect(
      await failure(repo(MockClient((_) async => http.Response('', 503)))),
      SearchErrorKind.unavailable,
    );
    expect(
      await failure(
        repo(MockClient((_) async => throw http.ClientException('x'))),
      ),
      SearchErrorKind.network,
    );
    expect(
      await failure(repo(MockClient((_) async => http.Response('nope', 200)))),
      SearchErrorKind.malformedResponse,
    );
    final never = Completer<http.Response>();
    expect(
      await failure(
        repo(
          MockClient((_) => never.future),
          timeout: const Duration(milliseconds: 20),
        ),
      ),
      SearchErrorKind.timeout,
    );
  });
}
