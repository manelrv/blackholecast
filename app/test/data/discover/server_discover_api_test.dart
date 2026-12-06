import 'dart:convert';

import 'package:blackholecast/data/discover/server_discover_api.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> podcast(String feed, String title, {Object? score}) => {
  'feedUrl': feed,
  'title': title,
  'author': 'Ana',
  'artwork': 'https://img.example.com/a.jpg',
  'language': 'es',
  'categories': [
    {'id': 62, 'name': 'History'},
  ],
  'podcastGuid': 'g-$title',
  'trendScore': score ?? 58,
};

http.Response json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

ServerDiscoverApi api(MockClient client, {String token = ''}) =>
    ServerDiscoverApi(
      baseUrl: Uri.parse('https://api.example.com'),
      client: client,
      userAgent: 'BlackholeCast/test',
      appToken: token,
    );

Future<SearchErrorKind> failureOf(Future<Object?> call) async {
  try {
    await call;
  } on SearchException catch (e) {
    return e.kind;
  }
  fail('expected SearchException');
}

void main() {
  test('newShows sends the languages and max with the app token; a feed '
      'that is not http(s) is dropped', () async {
    late http.Request seen;
    final result = await api(
      MockClient((request) async {
        seen = request;
        return json({
          'podcasts': [
            podcast('https://f.example.com/n.xml', 'Nuevo'),
            podcast('ftp://f.example.com/x.xml', 'Bad scheme'),
          ],
        });
      }),
      token: 'fake-token',
    ).newShows(languages: ['es', 'ca'], max: 20);
    expect(seen.url.path, '/v1/discover/newshows');
    expect(seen.url.queryParameters, {'lang': 'es,ca', 'max': '20'});
    expect(seen.headers['X-App-Token'], 'fake-token');
    expect(seen.followRedirects, isFalse);
    expect(result.single.title, 'Nuevo');
  });

  test('newShows without a language sends none; a body that does not match '
      'the API is malformed; a 503 is unavailable', () async {
    late http.Request seen;
    await api(
      MockClient((request) async {
        seen = request;
        return json({'podcasts': <Object>[]});
      }),
    ).newShows(languages: const []);
    expect(seen.url.queryParameters.containsKey('lang'), isFalse);

    expect(
      await failureOf(
        api(MockClient((_) async => json({'nope': 1}))).newShows(languages: []),
      ),
      SearchErrorKind.malformedResponse,
    );
    expect(
      await failureOf(
        api(MockClient((_) async => json({}, 503))).newShows(languages: []),
      ),
      SearchErrorKind.unavailable,
    );
  });

  test('trending sends the languages, category, max and app token', () async {
    late http.Request seen;
    final result = await api(
      MockClient((request) async {
        seen = request;
        return json({
          'podcasts': [
            podcast('https://f.example.com/h.xml', 'Hoy'),
            podcast('ftp://f.example.com/x.xml', 'Bad scheme'),
          ],
        });
      }),
      token: 'fake-token',
    ).trending(languages: ['es', 'ca'], category: 62, max: 20);
    expect(seen.url.path, '/v1/discover/trending');
    expect(seen.url.queryParameters, {
      'lang': 'es,ca',
      'cat': '62',
      'max': '20',
    });
    expect(seen.headers['X-App-Token'], 'fake-token');
    expect(seen.followRedirects, isFalse);
    // A feed that is not http(s) is dropped.
    expect(result.single.title, 'Hoy');
    expect(result.single.imageUrl, Uri.parse('https://img.example.com/a.jpg'));
    expect(result.single.categories.single.name, 'History');
    expect(result.single.podcastGuid, 'g-Hoy');
    expect(result.single.trendScore, 58);
  });

  test('trending without a language or category sends neither', () async {
    late http.Request seen;
    await api(
      MockClient((request) async {
        seen = request;
        return json({'podcasts': []});
      }),
    ).trending(languages: const []);
    expect(seen.url.queryParameters, {'max': '30'});
    expect(seen.headers.containsKey('X-App-Token'), isFalse);
  });

  test('homeSuggestions sends the language, max and app token; a feed that '
      'is not http(s) is dropped', () async {
    late http.Request seen;
    final result = await api(
      MockClient((request) async {
        seen = request;
        return json({
          'podcasts': [
            podcast('https://f.example.com/c.xml', 'Curado'),
            podcast('ftp://f.example.com/x.xml', 'Bad scheme'),
          ],
        });
      }),
      token: 'fake-token',
    ).homeSuggestions(language: 'es', max: 12);
    expect(seen.url.path, '/v1/discover/home');
    expect(seen.url.queryParameters, {'lang': 'es', 'max': '12'});
    expect(seen.headers['X-App-Token'], 'fake-token');
    expect(seen.headers['User-Agent'], 'BlackholeCast/test');
    expect(seen.followRedirects, isFalse);
    expect(result.single.title, 'Curado');
    expect(result.single.podcastGuid, 'g-Curado');
  });

  test('homeSuggestions without a language sends none and asks for 8; a '
      'body that does not match the API is malformed', () async {
    late http.Request seen;
    await api(
      MockClient((request) async {
        seen = request;
        return json({'podcasts': <Object>[]});
      }),
    ).homeSuggestions();
    expect(seen.url.queryParameters, {'max': '8'});
    expect(seen.headers.containsKey('X-App-Token'), isFalse);

    expect(
      await failureOf(
        api(MockClient((_) async => json({'nope': 1}))).homeSuggestions(),
      ),
      SearchErrorKind.malformedResponse,
    );
  });

  test('categories', () async {
    final result = await api(
      MockClient((request) async {
        expect(request.url.path, '/v1/discover/categories');
        return json({
          'categories': [
            {'id': 1, 'name': 'Arts'},
            {'id': 2, 'name': 'Arts-Books'},
          ],
        });
      }),
    ).categories();
    expect(
      [for (final c in result) '${c.id} ${c.name}'],
      ['1 Arts', '2 Arts-Books'],
    );
  });

  test('by GUID sends the guid; 404 is null; other failures throw', () async {
    late http.Request seen;
    final found = await api(
      MockClient((request) async {
        seen = request;
        return json(podcast('https://f.example.com/t.xml', 'Terra'));
      }),
    ).byGuid('abc');
    expect(seen.url.path, '/v1/podcasts/byguid');
    expect(seen.url.queryParameters, {'guid': 'abc'});
    expect(found!.title, 'Terra');

    final unknown = await api(
      MockClient(
        (_) async => json({
          'error': {'code': 'not_found', 'message': 'unknown podcast guid'},
        }, 404),
      ),
    ).byGuid('abc');
    expect(unknown, isNull);

    expect(
      await failureOf(
        api(MockClient((_) async => json({'error': {}}, 503))).byGuid('abc'),
      ),
      SearchErrorKind.unavailable,
    );
  });

  test('by person sends the name, returns the podcasts with a feed', () async {
    late http.Request seen;
    final result = await api(
      MockClient((request) async {
        seen = request;
        return json({
          'podcasts': [
            {
              'feedId': 1,
              'title': 'Hoy',
              'feedUrl': 'https://f.example.com/h.xml',
              'imageUrl': null,
              'language': 'es',
            },
            {
              'feedId': 2,
              'title': 'No feed',
              'feedUrl': null,
              'imageUrl': null,
              'language': null,
            },
          ],
          'episodes': [],
        });
      }),
    ).byPerson('Marta Ibáñez');
    expect(seen.url.path, '/v1/discover/byperson');
    expect(seen.url.queryParameters, {'q': 'Marta Ibáñez'});
    expect(result.map((p) => p.title), ['Hoy']);
    expect(result.single.language, 'es');
  });

  test('network and malformed answers are SearchExceptions', () async {
    expect(
      await failureOf(
        api(MockClient((_) async => throw http.ClientException('down')))
            .categories(),
      ),
      SearchErrorKind.network,
    );
    expect(
      await failureOf(
        api(MockClient((_) async => json({'nope': 1}))).categories(),
      ),
      SearchErrorKind.malformedResponse,
    );
    expect(
      await failureOf(
        api(MockClient((_) async => json({'nope': 1}))).trending(languages: []),
      ),
      SearchErrorKind.malformedResponse,
    );
  });
}
