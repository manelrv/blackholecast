import 'dart:convert';

import 'package:blackholecast/data/share/server_share_api.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _request = ShareRequest(
  kind: ShareKind.podcast,
  feedUrl: 'https://feeds.example.com/a.xml',
  title: 'Alpha',
);

Map<String, Object?> record({
  String url = 'https://share.blackholecast.com/k3m9x2tqa',
}) => {
  'code': 'k3m9x2tqa',
  'url': url,
  'kind': 'podcast',
  'feedUrl': 'https://feeds.example.com/a.xml',
  'episodeGuid': null,
  'podcastGuid': null,
  'stationId': null,
  'title': 'Alpha',
  'podcastTitle': null,
  'imageUrl': null,
  'description': null,
};

ServerShareApi api(MockClient client, {String token = 'fake-token'}) =>
    ServerShareApi(
      baseUrl: Uri.parse('https://api.example.com'),
      client: client,
      userAgent: 'BlackholeCast/test',
      appToken: token,
    );

http.Response json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _record({
  String kind = 'episode',
  String? feedUrl = 'https://example.com/feed.xml',
  String? episodeGuid = 'g1',
  String? stationId,
}) => {
  'code': 'k3m9x2abq',
  'url': 'https://share.blackholecast.com/k3m9x2abq',
  'kind': kind,
  'feedUrl': feedUrl,
  'episodeGuid': episodeGuid,
  'podcastGuid': null,
  'stationId': stationId,
  'title': 'Pilot',
  'podcastTitle': 'Alpha',
  'imageUrl': 'https://example.com/c.jpg',
  'description': 'Hello',
};

void main() {
  test('posts the body with the app token and returns the link', () async {
    late http.Request seen;
    final link = await api(
      MockClient((request) async {
        seen = request;
        return json(record(), 201);
      }),
    ).create(_request);
    expect(link.toString(), 'https://share.blackholecast.com/k3m9x2tqa');
    expect(seen.method, 'POST');
    expect(seen.url.toString(), 'https://api.example.com/v1/shares');
    expect(seen.headers['X-App-Token'], 'fake-token');
    expect(seen.headers['Content-Type'], startsWith('application/json'));
    expect(jsonDecode(seen.body), _request.toJson());
  });

  test('a repeated item (200) gives the link too', () async {
    final link = await api(MockClient((_) async => json(record(), 200)))
        .create(_request);
    expect(link.host, 'share.blackholecast.com');
  });

  for (final status in [400, 401, 429, 500, 503, 302]) {
    test('HTTP $status is a ShareException', () async {
      await expectLater(
        api(MockClient((_) async => json({'error': 'x'}, status)))
            .create(_request),
        throwsA(isA<ShareException>()),
      );
    });
  }

  test('a network failure is a ShareException', () async {
    await expectLater(
      api(MockClient((_) async => throw http.ClientException('down')))
          .create(_request),
      throwsA(isA<ShareException>()),
    );
  });

  test(
    'an answer that does not match the API or is not an http(s) URL',
    () async {
      await expectLater(
        api(MockClient((_) async => json({'nope': 1}, 201))).create(_request),
        throwsA(isA<ShareException>()),
      );
      await expectLater(
        api(
          MockClient(
            (_) async => json(record(url: 'javascript:alert(1)'), 201),
          ),
        ).create(_request),
        throwsA(isA<ShareException>()),
      );
    },
  );

  test('without a server nothing can be created', () async {
    var calls = 0;
    await expectLater(
      ServerShareApi(
        baseUrl: null,
        client: MockClient((_) async {
          calls++;
          return json(record(), 201);
        }),
        userAgent: 'test',
      ).create(_request),
      throwsA(isA<ShareException>()),
    );
    expect(calls, 0);
  });

  group('byCode', () {
    late List<http.Request> requests;

    ServerShareApi api(http.Response Function(http.Request) answer) {
      requests = [];
      return ServerShareApi(
        baseUrl: Uri.parse('https://api.example.com'),
        client: MockClient((request) async {
          requests.add(request);
          return answer(request);
        }),
        userAgent: 'test',
        appToken: 'tok',
      );
    }

    test('reads the public record on the share host, not the API, and '
        'maps an episode', () async {
      final item = await api((_) => http.Response(jsonEncode(_record()), 200))
          .byCode('k3m9x2abq');
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.toString(),
        'https://share.blackholecast.com/k3m9x2abq.json',
      );
      // Public read: the app token never goes to the share host.
      expect(requests.single.headers.containsKey('X-App-Token'), isFalse);
      expect(requests.single.followRedirects, isFalse);
      expect(item!.kind, SharedKind.episode);
      expect(item.feedUrl, Uri.parse('https://example.com/feed.xml'));
      expect(item.episodeGuid, 'g1');
      expect(item.title, 'Pilot');
      expect(item.podcastTitle, 'Alpha');
      expect(item.imageUrl, Uri.parse('https://example.com/c.jpg'));
    });

    test('both link forms resolve through the same share host URL', () async {
      for (final text in [
        'https://share.blackholecast.com/k3m9x2abq?t=90',
        'blackholecast://share/k3m9x2abq?t=90',
      ]) {
        final outcome = await resolveShareLink(
          api((_) => http.Response(jsonEncode(_record()), 200)),
          parseShareLink(text)!,
        );
        expect(outcome, isA<ShareOpenEpisode>(), reason: text);
        expect(
          requests.single.url.toString(),
          'https://share.blackholecast.com/k3m9x2abq.json',
          reason: text,
        );
      }
    });

    test('resolving works without a configured API', () async {
      final item = await ServerShareApi(
        baseUrl: null,
        client: MockClient(
          (_) async => http.Response(jsonEncode(_record()), 200),
        ),
        userAgent: 'test',
      ).byCode('k3m9x2abq');
      expect(item!.title, 'Pilot');
    });

    test('maps a podcast and a radio station', () async {
      final podcast = await api(
        (_) => http.Response(
          jsonEncode(_record(kind: 'podcast', episodeGuid: null)),
          200,
        ),
      ).byCode('k3m9x2abq');
      expect(podcast!.kind, SharedKind.podcast);
      final radio = await api(
        (_) => http.Response(
          jsonEncode(
            _record(
              kind: 'radio',
              feedUrl: null,
              episodeGuid: null,
              stationId: 'curated:rne',
            ),
          ),
          200,
        ),
      ).byCode('k3m9x2abq');
      expect(radio!.kind, SharedKind.radio);
      expect(radio.stationId, 'curated:rne');
    });

    test('a 404 is null', () async {
      final item = await api((_) => http.Response('{"error":"not_found"}', 404))
          .byCode('k3m9x2abq');
      expect(item, isNull);
    });

    test('a 410 (a link taken down) is null, like a 404', () async {
      final item = await api(
        (_) => http.Response('{"error":"share_removed"}', 410),
      ).byCode('k3m9x2abq');
      expect(item, isNull);
    });

    test('a 500 is a failure, not "not found"', () async {
      await expectLater(
        api((_) => http.Response('', 500)).byCode('k3m9x2abq'),
        throwsA(
          isA<SearchException>().having(
            (e) => e.kind,
            'kind',
            SearchErrorKind.unavailable,
          ),
        ),
      );
    });

    test('a kind this version does not know, or a record without its '
        'identity, is not openable (null)', () async {
      for (final record in [
        _record(kind: 'playlist'),
        _record(episodeGuid: null),
        _record(feedUrl: null),
        _record(kind: 'radio', feedUrl: null, episodeGuid: null),
        _record(feedUrl: 'file:///etc/passwd'),
      ]) {
        final item = await api((_) => http.Response(jsonEncode(record), 200))
            .byCode('k3m9x2abq');
        expect(item, isNull, reason: '$record');
      }
    });

    test('server errors and bad bodies are failures', () async {
      await expectLater(
        api((_) => http.Response('', 503)).byCode('k3m9x2abq'),
        throwsA(isA<SearchException>()),
      );
      await expectLater(
        api((_) => http.Response('{"x":1}', 200)).byCode('k3m9x2abq'),
        throwsA(
          isA<SearchException>().having(
            (e) => e.kind,
            'kind',
            SearchErrorKind.malformedResponse,
          ),
        ),
      );
    });
  });
}
