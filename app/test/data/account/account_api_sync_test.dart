import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

/// `POST /v1/sync` over [AccountApi]: the request as it goes out and every
/// answer mapped to a [SyncFailureKind].
void main() {
  Map<String, Object?> okBody({bool more = false}) => {
    'cursor': '7',
    'server_time': 1700000000000,
    'more': more,
    'changes': {
      'subscriptions': <Object?>[],
      'episode_states': <Object?>[],
      'queue': null,
      'settings': <Object?>[],
    },
  };

  AccountApi api(
    Future<http.Response> Function(http.Request) handler, {
    String baseUrl = 'https://10.0.0.2:8080',
    Duration? syncTimeout,
  }) => AccountApi(
    baseUrl: Uri.parse(baseUrl),
    client: MockClient(handler),
    userAgent: 'BlackholeCast/test',
    appToken: 'fake-app-token',
    syncTimeout: syncTimeout ?? const Duration(seconds: 30),
  );

  Future<SyncFailureKind> kindOf(Future<Object?> Function() call) async {
    try {
      await call();
    } on SyncException catch (e) {
      return e.kind;
    }
    throw StateError('expected SyncException');
  }

  test('a podcast_settings entry that does not parse is dropped, its '
      'siblings and the other kinds are kept', () async {
    Map<String, Object?> item(Object? intro, String feed) => {
      'feed_url': feed,
      'speed': null,
      'skip_intro_seconds': intro,
      'skip_outro_seconds': 0,
      'episode_sort': null,
      'updated_at': 5,
      'device_id': 'd',
    };
    final body = okBody();
    (body['changes']! as Map<String, Object?>)['podcast_settings'] = [
      item(5, 'https://a.example.com/1'),
      item(12.5, 'https://a.example.com/2'),
      item('5', 'https://a.example.com/3'),
      'nope',
      item(10, 'https://a.example.com/4'),
    ];
    final client = api((_) async => jsonResponse(200, body));
    final response = await client.sync('tok', const SyncRequest());
    expect(
      [for (final p in response.changes.podcastSettings!) p.feedUrl],
      ['https://a.example.com/1', 'https://a.example.com/4'],
    );
    expect(response.cursor, '7');
  });

  test('sends the request with the bearer token and the app token', () async {
    late http.Request seen;
    final client = api((request) async {
      seen = request;
      return jsonResponse(200, okBody());
    });
    final response = await client.sync(
      'tok',
      const SyncRequest(
        cursor: '3',
        changes: SyncChanges(
          settings: [
            SyncSetting(
              key: 'playback_speed',
              value: 1.5,
              updatedAt: 5,
              deviceId: 'd',
            ),
          ],
        ),
      ),
    );
    expect(seen.method, 'POST');
    expect(seen.url.toString(), 'https://10.0.0.2:8080/v1/sync');
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(seen.headers['X-App-Token'], 'fake-app-token');
    expect(seen.headers['Content-Type'], startsWith('application/json'));
    expect(seen.followRedirects, isFalse);
    expect(jsonDecode(seen.body), {
      'cursor': '3',
      'changes': {
        'settings': [
          {
            'key': 'playback_speed',
            'value': 1.5,
            'updated_at': 5,
            'device_id': 'd',
          },
        ],
      },
    });
    expect(response.cursor, '7');
    expect(response.serverTime, 1700000000000);
    expect(response.more, isFalse);
  });

  test('a first request has a null cursor omitted and no changes', () async {
    late http.Request seen;
    final client = api((request) async {
      seen = request;
      return jsonResponse(200, okBody());
    });
    await client.sync('tok', const SyncRequest());
    expect(jsonDecode(seen.body), <String, Object?>{});
  });

  final cases = <String, (http.Response Function(), SyncFailureKind)>{
    '400 invalid_cursor': (
      () => errorResponse(400, 'invalid_cursor'),
      SyncFailureKind.invalidCursor,
    ),
    '400 invalid_request': (
      () => errorResponse(400, 'invalid_request'),
      SyncFailureKind.invalidRequest,
    ),
    '401': (
      () => errorResponse(401, 'unauthorized'),
      SyncFailureKind.unauthorized,
    ),
    '503 accounts_unavailable': (
      () => errorResponse(503, 'accounts_unavailable'),
      SyncFailureKind.unavailable,
    ),
    '429': (
      () => errorResponse(429, 'rate_limited'),
      SyncFailureKind.rateLimited,
    ),
    '500': (() => errorResponse(500, 'internal_error'), SyncFailureKind.server),
    '502 from a proxy': (
      () => http.Response('bad gateway', 502),
      SyncFailureKind.server,
    ),
    '302': (() => http.Response('', 302), SyncFailureKind.unknown),
    '200 with an unreadable body': (
      () => http.Response('not json', 200),
      SyncFailureKind.unknown,
    ),
    '200 with the wrong shape': (
      () => jsonResponse(200, {'cursor': 1}),
      SyncFailureKind.unknown,
    ),
  };
  cases.forEach((name, expected) {
    test('$name → ${expected.$2.name}', () async {
      final client = api((_) async => expected.$1());
      expect(
        await kindOf(() => client.sync('tok', const SyncRequest())),
        expected.$2,
      );
    });
  });

  test(
    'the failure keeps the HTTP status, and only when there is one',
    () async {
      Future<int?> statusOf(http.Response Function() response) async {
        final client = api((_) async => response());
        try {
          await client.sync('tok', const SyncRequest());
        } on SyncException catch (e) {
          return e.statusCode;
        }
        return -1;
      }

      expect(await statusOf(() => errorResponse(500, 'internal_error')), 500);
      expect(await statusOf(() => http.Response('bad gateway', 502)), 502);
      expect(await statusOf(() => errorResponse(429, 'rate_limited')), 429);
      expect(await statusOf(() => errorResponse(401, 'unauthorized')), 401);
      expect(await statusOf(() => http.Response('not json', 200)), isNull);
      final down = api((_) async => throw http.ClientException('down'));
      await expectLater(
        down.sync('t', const SyncRequest()),
        throwsA(
          isA<SyncException>().having((e) => e.statusCode, 'status', null),
        ),
      );
    },
  );

  test('a connection error is a network failure', () async {
    final client = api((_) async => throw http.ClientException('down'));
    expect(
      await kindOf(() => client.sync('t', const SyncRequest())),
      SyncFailureKind.network,
    );
  });

  test('a timeout is a network failure and uses the sync deadline', () async {
    final client = api(
      (_) => Completer<http.Response>().future,
      syncTimeout: const Duration(milliseconds: 30),
    );
    expect(
      await kindOf(() => client.sync('t', const SyncRequest())),
      SyncFailureKind.network,
    );
  });

  test('a cleartext base URL sends nothing and is unavailable', () async {
    var requests = 0;
    final client = api((_) async {
      requests++;
      return jsonResponse(200, okBody());
    }, baseUrl: 'http://10.0.0.2:8080');
    expect(
      await kindOf(() => client.sync('t', const SyncRequest())),
      SyncFailureKind.unavailable,
    );
    expect(requests, 0);
  });

  test('errors carry no payload', () async {
    final client = api((_) async => errorResponse(500, 'internal_error'));
    try {
      await client.sync('secret-token', const SyncRequest());
    } on SyncException catch (e) {
      expect(e.toString(), 'SyncException(server)');
    }
  });
}
