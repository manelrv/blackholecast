import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/network/app_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final api = Uri.parse('https://api.example.com');
  late http.BaseRequest seen;
  late int required;
  late int served;

  AppApiClient client(
    Future<http.Response> Function(http.Request) handler, {
    String? platform = 'ios',
    Uri? base,
  }) => AppApiClient(
    inner: MockClient((r) {
      seen = r;
      return handler(r);
    }),
    apiBase: base ?? api,
    platform: platform,
    build: 19,
    onUpgradeRequired: () => required++,
    onServed: () => served++,
  );

  setUp(() {
    required = 0;
    served = 0;
  });

  const upgrade = '{"error":{"code":"upgrade_required","message":"update"}}';

  group('headers', () {
    test(
      'a /v1 request to the API carries the platform and the build',
      () async {
        await client((_) async => http.Response('{}', 200))
            .get(Uri.parse('https://api.example.com/v1/search?q=a'));
        expect(seen.headers['X-App-Platform'], 'ios');
        expect(seen.headers['X-App-Build'], '19');
      },
    );

    test('every platform name is sent as is', () async {
      for (final p in ['ios', 'android', 'macos', 'windows', 'linux']) {
        await client(
          (_) async => http.Response('{}', 200),
          platform: p,
        ).get(Uri.parse('https://api.example.com/v1/radio/stations'));
        expect(seen.headers['X-App-Platform'], p);
      }
    });

    test('an API behind a path prefix is recognised', () async {
      await client(
        (_) async => http.Response('{}', 200),
        base: Uri.parse('https://api.example.com/bhc/'),
      ).get(Uri.parse('https://api.example.com/bhc/v1/shares'));
      expect(seen.headers['X-App-Build'], '19');
    });

    test(
      'a base path with repeated slashes matches what the clients send',
      () async {
        final base = Uri.parse('https://api.example.test/edge//podcasts/');
        for (final path in [
          '/edge/podcasts/v1/search',
          '/edge//podcasts/v1/search',
          '/edge///podcasts/v1/search',
        ]) {
          await client(
            (_) async => http.Response('{}', 200),
            base: base,
          ).get(Uri.https('api.example.test', path));
          expect(seen.headers['X-App-Build'], '19', reason: path);
        }
        for (final other in [
          Uri.https('api.example.test', '/edge/other/v1/search'),
          Uri.https('api.example.test', '/edge/podcasts/health'),
          Uri.https('other.example.test', '/edge/podcasts/v1/search'),
        ]) {
          await client(
            (_) async => http.Response('{}', 200),
            base: base,
          ).get(other);
          expect(
            seen.headers.containsKey('X-App-Build'),
            isFalse,
            reason: '$other',
          );
        }
      },
    );

    test('other hosts get neither header', () async {
      for (final url in [
        'https://feeds.example.org/v1/feed.xml',
        'https://itunes.apple.com/search?term=a',
        'https://de1.api.radio-browser.info/json/stations',
        'https://api.example.com.evil.test/v1/search',
        'http://api.example.com/v1/search',
        'https://api.example.com:8443/v1/search',
      ]) {
        await client((_) async => http.Response('{}', 200)).get(Uri.parse(url));
        expect(
          seen.headers.containsKey('X-App-Platform'),
          isFalse,
          reason: url,
        );
        expect(seen.headers.containsKey('X-App-Build'), isFalse, reason: url);
      }
    });

    test('the API host outside /v1 gets neither header', () async {
      await client((_) async => http.Response('{}', 200))
          .get(Uri.parse('https://api.example.com/health'));
      expect(seen.headers.containsKey('X-App-Build'), isFalse);
    });

    test('with no server configured nothing is added', () async {
      final c = AppApiClient(
        inner: MockClient((r) async {
          seen = r;
          return http.Response('{}', 200);
        }),
        apiBase: null,
        platform: 'ios',
        build: 19,
        onUpgradeRequired: () => required++,
        onServed: () => served++,
      );
      await c.get(Uri.parse('https://api.example.com/v1/search'));
      expect(seen.headers.containsKey('X-App-Build'), isFalse);
    });

    test('an unknown platform sends no header', () async {
      await client(
        (_) async => http.Response('{}', 200),
        platform: null,
      ).get(Uri.parse('https://api.example.com/v1/search'));
      expect(seen.headers.containsKey('X-App-Platform'), isFalse);
      expect(seen.headers.containsKey('X-App-Build'), isFalse);
    });

    test('the other headers of the caller stay', () async {
      final request = http.Request(
        'GET',
        Uri.parse('https://api.example.com/v1/search'),
      )..headers['X-App-Token'] = 't';
      await client((_) async => http.Response('{}', 200)).send(request);
      expect(seen.headers['X-App-Token'], 't');
    });
  });

  group('minimum build', () {
    final url = Uri.parse('https://api.example.com/v1/announcements');

    test(
      '426 upgrade_required is reported and the caller still sees it',
      () async {
        final response = await client((_) async => http.Response(upgrade, 426))
            .get(url);
        expect(required, 1);
        expect(served, 0);
        expect(response.statusCode, 426);
        expect(response.body, upgrade);
      },
    );

    test('426 with another code does not block', () async {
      await client(
        (_) async => http.Response('{"error":{"code":"other"}}', 426),
      ).get(url);
      expect(required, 0);
    });

    test('426 with a body that is not JSON does not block', () async {
      await client((_) async => http.Response('Upgrade', 426)).get(url);
      expect(required, 0);
    });

    test('500, 401 and 429 do not block and are not served', () async {
      for (final status in [500, 401, 429]) {
        await client((_) async => http.Response(upgrade, status)).get(url);
      }
      expect(required, 0);
      expect(served, 0);
    });

    test('426 from another host never blocks', () async {
      await client((_) async => http.Response(upgrade, 426))
          .get(Uri.parse('https://feeds.example.org/feed.xml'));
      expect(required, 0);
    });

    test('a 2xx from the API is reported as served', () async {
      await client((_) async => http.Response('{}', 200)).get(url);
      expect(served, 1);
    });

    test(
      'a timeout and a network error pass through and decide nothing',
      () async {
        await expectLater(
          client((_) async => throw TimeoutException('slow')).get(url),
          throwsA(isA<TimeoutException>()),
        );
        await expectLater(
          client((_) async => throw const SocketException('offline')).get(url),
          throwsA(isA<SocketException>()),
        );
        expect(required, 0);
        expect(served, 0);
      },
    );
  });
}
