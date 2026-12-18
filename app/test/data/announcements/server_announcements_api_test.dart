import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/data/announcements/server_announcements_api.dart';
import 'package:blackholecast/domain/announcements.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> wire(String id, {String kind = 'info', Object? link}) => {
  'id': id,
  'kind': kind,
  'critical': false,
  'title': 'Title $id',
  'body': 'Body $id',
  'link': link,
  'startsAt': '2026-05-01T00:00:00Z',
  'endsAt': '2026-06-01T00:00:00Z',
};

http.Response json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

ServerAnnouncementsApi api(MockClient client, {Duration? timeout}) =>
    ServerAnnouncementsApi(
      baseUrl: Uri.parse('https://api.example.com'),
      client: client,
      userAgent: 'BlackholeCast/test',
      appToken: 'fake-token',
      timeout: timeout ?? const Duration(seconds: 5),
    );

void main() {
  test('sends platform, build and lang with the app token and no account, '
      'and reads the list', () async {
    late http.Request seen;
    final list = await api(
      MockClient((request) async {
        seen = request;
        return json({
          'announcements': [
            wire('a', kind: 'maintenance', link: 'https://example.com/m'),
          ],
        });
      }),
    ).fetch(platform: 'ios', build: appBuild, lang: 'es');
    expect(seen.url.path, '/v1/announcements');
    expect(seen.url.queryParameters, {
      'platform': 'ios',
      'build': '$appBuild',
      'lang': 'es',
    });
    expect(seen.headers['X-App-Token'], 'fake-token');
    expect(seen.headers.containsKey('Authorization'), isFalse);
    expect(list.single.id, 'a');
    expect(list.single.kind, AnnouncementKind.maintenance);
    expect(list.single.link, 'https://example.com/m');
    expect(list.single.endsAt, DateTime.utc(2026, 6, 1));
  });

  test('leaves out what it does not know', () async {
    late http.Request seen;
    await api(
      MockClient((request) async {
        seen = request;
        return json({'announcements': []});
      }),
    ).fetch();
    expect(seen.url.query, isEmpty);
  });

  test('a kind it does not know is info', () async {
    final list = await api(
      MockClient(
        (_) async => json({
          'announcements': [wire('a', kind: 'party')],
        }),
      ),
    ).fetch();
    expect(list.single.kind, AnnouncementKind.info);
  });

  test('every failure throws: 500, 404, 503, invalid JSON, not the shape, '
      'network', () async {
    for (final client in [
      MockClient((_) async => json({'error': 'x'}, 500)),
      MockClient((_) async => json({'error': 'x'}, 404)),
      MockClient((_) async => json({'error': 'x'}, 503)),
      MockClient((_) async => http.Response('<html>', 200)),
      MockClient((_) async => json({'announcements': 'no'})),
      MockClient((_) async => json([1, 2])),
      MockClient((_) async => throw http.ClientException('down')),
    ]) {
      await expectLater(api(client).fetch(), throwsA(anything));
    }
  });

  test('gives up after the timeout and the default is short', () async {
    await expectLater(
      api(
        MockClient((_) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 20),
      ).fetch(),
      throwsA(anything),
    );
    expect(
      ServerAnnouncementsApi(
        baseUrl: Uri.parse('https://api.example.com'),
        client: MockClient((_) async => json({})),
        userAgent: 'x',
      ).timeout,
      const Duration(seconds: 5),
    );
  });

  test('platform names follow the server', () {
    expect(announcementPlatformName('iOS'), 'ios');
    expect(announcementPlatformName('macOS'), 'macos');
    expect(announcementPlatformName('android'), 'android');
    expect(announcementPlatformName('windows'), 'windows');
    expect(announcementPlatformName('linux'), 'linux');
    expect(announcementPlatformName('fuchsia'), isNull);
  });
}
