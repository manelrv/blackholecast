import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/search/fallback_search_repository.dart';
import 'package:blackholecast/data/search/itunes_search_repository.dart';
import 'package:blackholecast/data/search/server_search_repository.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const serverHost = 'api.example.test';

typedef Handler = Future<http.Response> Function(http.Request request);

class Harness {
  Harness({
    required this.server,
    required this.itunes,
    bool configured = true,
  }) {
    final client = MockClient((request) {
      calls.add(request.url.host);
      return request.url.host == serverHost ? server(request) : itunes(request);
    });
    repository = FallbackSearchRepository(
      primary: configured
          ? ServerSearchRepository(
              baseUrl: Uri.parse('https://$serverHost'),
              client: client,
              userAgent: 'BlackholeCast/test',
              timeout: const Duration(milliseconds: 30),
            )
          : null,
      fallback: ItunesSearchRepository(
        client: client,
        userAgent: 'BlackholeCast/test',
        timeout: const Duration(milliseconds: 30),
      ),
    );
  }

  final Handler server;
  final Handler itunes;
  final calls = <String>[];
  late final FallbackSearchRepository repository;
}

Future<http.Response> serverOk(http.Request _) async => http.Response(
  jsonEncode({
    'results': [
      {
        'feedUrl': 'https://example.com/server.xml',
        'title': 'From server',
        'author': null,
        'imageUrl': null,
        'description': null,
        'episodeCount': null,
        'language': null,
      },
    ],
  }),
  200,
);

Future<http.Response> itunesOk(http.Request _) async => http.Response(
  jsonEncode({
    'results': [
      {'collectionName': 'From iTunes', 'feedUrl': 'https://example.com/i.xml'},
    ],
  }),
  200,
);

void main() {
  test('server answers: iTunes is not called', () async {
    final h = Harness(server: serverOk, itunes: itunesOk);
    final results = await h.repository.search('x');

    expect(results.single.title, 'From server');
    expect(results.single.source, SearchSource.server);
    expect(h.calls, [serverHost]);
  });

  test('repeated feeds from the server are listed once', () async {
    Map<String, Object?> entry(String title) => {
      'feedUrl': 'https://example.com/server.xml',
      'title': title,
      'author': null,
      'imageUrl': null,
      'description': null,
      'episodeCount': null,
      'language': null,
    };
    final h = Harness(
      server: (_) async => http.Response(
        jsonEncode({
          'results': [entry('One'), entry('Two')],
        }),
        200,
      ),
      itunes: itunesOk,
    );
    expect((await h.repository.search('x')).map((e) => e.title), ['One']);
  });

  test('server answers with an empty list: no fallback', () async {
    final h = Harness(
      server: (_) async => http.Response('{"results":[]}', 200),
      itunes: itunesOk,
    );
    expect(await h.repository.search('x'), isEmpty);
    expect(h.calls, [serverHost]);
  });

  test('not configured: straight to iTunes', () async {
    final h = Harness(server: serverOk, itunes: itunesOk, configured: false);
    final results = await h.repository.search('x');

    expect(results.single.source, SearchSource.itunes);
    expect(h.calls, ['itunes.apple.com']);
  });

  final fallbackCases = <String, Handler>{
    '500': (_) async => http.Response('', 500),
    '401 unauthorized': (_) async =>
        http.Response('{"error":{"code":"unauthorized","message":"x"}}', 401),
    '503 search_unavailable': (_) async => http.Response(
      '{"error":{"code":"search_unavailable","message":"x"}}',
      503,
    ),
    'timeout': (_) => Completer<http.Response>().future,
    'network error': (_) async => throw http.ClientException('down'),
    'malformed body': (_) async => http.Response('<html>', 200),
  };
  for (final MapEntry(key: name, value: server) in fallbackCases.entries) {
    test('server $name: falls back to iTunes', () async {
      final h = Harness(server: server, itunes: itunesOk);
      final results = await h.repository.search('x');

      expect(results.single.title, 'From iTunes');
      expect(h.calls, [serverHost, 'itunes.apple.com']);
    });
  }

  test('400 is not a fallback case: the validation error surfaces', () async {
    final h = Harness(
      server: (_) async => http.Response(
        '{"error":{"code":"invalid_query","message":"x"}}',
        400,
      ),
      itunes: itunesOk,
    );
    await expectLater(
      h.repository.search('x'),
      throwsA(
        isA<SearchException>().having(
          (e) => e.kind,
          'kind',
          SearchErrorKind.invalidQuery,
        ),
      ),
    );
    expect(h.calls, [serverHost]);
  });

  test('both sources fail: the iTunes error surfaces', () async {
    final h = Harness(
      server: (_) async => http.Response('', 503),
      itunes: (_) async => throw http.ClientException('offline'),
    );
    await expectLater(
      h.repository.search('x'),
      throwsA(
        isA<SearchException>().having(
          (e) => e.kind,
          'kind',
          SearchErrorKind.network,
        ),
      ),
    );
    expect(h.calls, [serverHost, 'itunes.apple.com']);
  });
}
