import 'dart:convert';

import 'package:blackholecast/data/share/server_share_api.dart';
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

  test('the unconfigured API always fails', () async {
    await expectLater(
      const UnconfiguredShareApi().create(_request),
      throwsA(isA<ShareException>()),
    );
  });
}
