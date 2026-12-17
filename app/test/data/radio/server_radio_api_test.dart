import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/radio/radio_api.dart';
import 'package:blackholecast/data/radio/server_radio_api.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> station(
  String id, {
  String name = 'RAC1',
  String streamUrl = 'https://live.example.com/rac1',
  Object? favicon = 'https://img.example.com/rac1.png',
  Object? homepage = 'https://rac1.example.com',
}) => {
  'id': id,
  'name': name,
  'streamUrl': streamUrl,
  'homepage': homepage,
  'favicon': favicon,
  'countryCode': 'ES',
  'languages': ['ca', 'es'],
  'tags': ['news'],
  'codec': 'MP3',
  'bitrate': 128,
  'hls': false,
  'curated': true,
};

http.Response json(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

ServerRadioApi api(
  MockClient client, {
  String token = '',
  Duration timeout = const Duration(seconds: 8),
  String base = 'https://api.example.com',
}) => ServerRadioApi(
  baseUrl: Uri.parse(base),
  client: client,
  userAgent: 'BlackholeCast/test',
  appToken: token,
  timeout: timeout,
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
  group('search', () {
    test('sends the text, filters and limit with the app token and no '
        'redirects; maps the station to the domain', () async {
      late http.Request seen;
      final result = await api(
        MockClient((request) async {
          seen = request;
          return json({
            'stations': [station('curated:rac1')],
          });
        }),
        token: 'fake-token',
      ).search('rac1', country: 'ES', language: 'ca', limit: 10);
      expect(seen.url.path, '/v1/radio/search');
      expect(seen.url.queryParameters, {
        'q': 'rac1',
        'country': 'ES',
        'language': 'ca',
        'limit': '10',
      });
      expect(seen.headers['X-App-Token'], 'fake-token');
      expect(seen.headers['User-Agent'], 'BlackholeCast/test');
      expect(seen.followRedirects, isFalse);
      expect(
        result.single,
        const RadioStation(
          id: 'curated:rac1',
          name: 'RAC1',
          streamUrl: 'https://live.example.com/rac1',
          homepage: 'https://rac1.example.com',
          favicon: 'https://img.example.com/rac1.png',
          countryCode: 'ES',
          languages: ['ca', 'es'],
          tags: ['news'],
          codec: 'MP3',
          bitrate: 128,
          curated: true,
        ),
      );
    });

    test('without filters sends only the text and the limit, and no token '
        'header without a token', () async {
      late http.Request seen;
      await api(
        MockClient((request) async {
          seen = request;
          return json({'stations': <Object>[]});
        }),
      ).search('flaix');
      expect(seen.url.queryParameters, {'q': 'flaix', 'limit': '20'});
      expect(seen.headers.containsKey('X-App-Token'), isFalse);
    });

    test('a station that cannot play is dropped; a bad logo is only '
        'dropped from the station', () async {
      final result = await api(
        MockClient(
          (_) async => json({
            'stations': [
              station('a', streamUrl: 'ftp://live.example.com/a'),
              station('b', favicon: 'data:image/png;base64,AAAA'),
              station('c', favicon: null, homepage: null),
              station('', name: 'No id'),
              station('d', name: '  '),
            ],
          }),
        ),
      ).search('x');
      expect([for (final s in result) s.id], ['b', 'c']);
      expect(result.first.favicon, isNull);
      expect(result.last.homepage, isNull);
    });

    test('keeps the path of a base URL that has one', () async {
      late http.Request seen;
      await api(
        MockClient((request) async {
          seen = request;
          return json({'stations': <Object>[]});
        }),
        base: 'https://api.example.com/bhc/',
      ).search('x');
      expect(seen.url.path, '/bhc/v1/radio/search');
    });
  });

  group('featured', () {
    test('sends the country, language and limit', () async {
      late http.Request seen;
      final result = await api(
        MockClient((request) async {
          seen = request;
          return json({
            'stations': [station('curated:rac1')],
          });
        }),
        token: 'fake-token',
      ).featured(country: 'ES', language: 'ca', limit: 12);
      expect(seen.url.path, '/v1/radio/featured');
      expect(seen.url.queryParameters, {
        'country': 'ES',
        'language': 'ca',
        'limit': '12',
      });
      expect(seen.headers['X-App-Token'], 'fake-token');
      expect(result.single.id, 'curated:rac1');
    });

    test('without a language sends none', () async {
      late http.Request seen;
      await api(
        MockClient((request) async {
          seen = request;
          return json({'stations': <Object>[]});
        }),
      ).featured(country: 'FR');
      // 50 (the server's maximum): the 31 curated Spanish stations plus
      // radio-browser's popular ones still fit (T6).
      expect(seen.url.queryParameters, {'country': 'FR', 'limit': '50'});
    });
  });

  group('station', () {
    test('asks for the id as one path segment; 404 is null', () async {
      late http.Request seen;
      final found = await api(
        MockClient((request) async {
          seen = request;
          return json(station('curated:rac1'));
        }),
        token: 'fake-token',
      ).station('curated:rac1');
      expect(seen.url.pathSegments, [
        'v1',
        'radio',
        'stations',
        'curated:rac1',
      ]);
      expect(seen.headers['X-App-Token'], 'fake-token');
      expect(found?.name, 'RAC1');

      expect(
        await api(MockClient((_) async => json({}, 404))).station('x'),
        isNull,
      );
    });

    test('a station that cannot play is null', () async {
      expect(
        await api(
          MockClient((_) async => json(station('a', streamUrl: 'rtsp://x/a'))),
        ).station('a'),
        isNull,
      );
    });
  });

  group('errors', () {
    test('400 is an invalid query, never retried as another kind', () async {
      expect(
        await failureOf(
          api(MockClient((_) async => json({'error': 'x'}, 400))).search('x'),
        ),
        SearchErrorKind.invalidQuery,
      );
    });

    test('503 radio_unavailable and radio_upstream_failed, and any other '
        'failure status, are unavailable', () async {
      for (final (status, code) in [
        (503, 'radio_unavailable'),
        (503, 'radio_upstream_failed'),
        (401, 'unauthorized'),
        (429, 'rate_limited'),
        (302, 'moved'),
      ]) {
        expect(
          await failureOf(
            api(MockClient((_) async => json({'error': code}, status)))
                .featured(country: 'ES'),
          ),
          SearchErrorKind.unavailable,
          reason: '$status $code',
        );
      }
    });

    test('no network and a timeout are told apart', () async {
      expect(
        await failureOf(
          api(MockClient((_) async => throw const SocketException('down')))
              .search('x'),
        ),
        SearchErrorKind.network,
      );
      expect(
        await failureOf(
          api(
            MockClient((_) => Completer<http.Response>().future),
            timeout: const Duration(milliseconds: 20),
          ).search('x'),
        ),
        SearchErrorKind.timeout,
      );
    });

    test('an answer that does not match the API is malformed', () async {
      for (final body in [
        {'stations': null},
        {'nope': 1},
        {
          'stations': [
            {'id': 'a'},
          ],
        },
      ]) {
        expect(
          await failureOf(api(MockClient((_) async => json(body))).search('x')),
          SearchErrorKind.malformedResponse,
          reason: '$body',
        );
      }
      expect(
        await failureOf(
          api(MockClient((_) async => http.Response('<html>', 200)))
              .search('x'),
        ),
        SearchErrorKind.malformedResponse,
      );
    });

    test(
      'a build without a server fails every call as not configured',
      () async {
        const unconfigured = UnconfiguredRadioApi();
        for (final call in [
          unconfigured.search('x'),
          unconfigured.featured(country: 'ES'),
          unconfigured.station('x'),
        ]) {
          expect(await failureOf(call), SearchErrorKind.notConfigured);
        }
      },
    );
  });

  group('favourite snapshot', () {
    test('a station becomes a valid favourite and plays again as the same '
        'station', () async {
      final result = await api(
        MockClient(
          (_) async => json({
            'stations': [station('curated:rac1')],
          }),
        ),
      ).search('rac1');
      final favourite = FavouriteStation.of(result.single);
      expect(favourite.isValid, isTrue);
      expect(favourite.id, 'curated:rac1');
      expect(favourite.name, 'RAC1');
      expect(favourite.streamUrl, 'https://live.example.com/rac1');
      expect(favourite.favicon, 'https://img.example.com/rac1.png');
      expect(favourite.countryCode, 'ES');
      expect(favourite.languages, ['ca', 'es']);
      final back = favourite.toStation();
      expect(back.id, result.single.id);
      expect(back.streamUrl, result.single.streamUrl);
      expect(back.name, result.single.name);
      expect(back.favicon, result.single.favicon);
      expect(back.countryCode, 'ES');
      expect(back.languages, ['ca', 'es']);
      expect(back.curated, isTrue);
      expect(
        const FavouriteStation(
          id: 'uuid-1',
          name: 'n',
          streamUrl: 'https://x.test/s',
        ).toStation().curated,
        isFalse,
      );
    });
  });
}
