import 'dart:io';

import 'package:cupertino_http/cupertino_http.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/testing.dart';
import 'package:blackholecast/data/network/platform_http_client.dart';

void main() {
  group('createPlatformHttpClient', () {
    final apple = MockClient((_) async => http.Response('', 200));
    final fallback = MockClient((_) async => http.Response('', 200));
    final cronet = MockClient((_) async => http.Response('', 200));

    http.Client pick(TargetPlatform platform) => createPlatformHttpClient(
      platform: platform,
      apple: () => apple,
      android: () => cronet,
      fallback: () => fallback,
    );

    test('URLSession client on iOS and macOS', () {
      expect(pick(TargetPlatform.iOS), same(apple));
      expect(pick(TargetPlatform.macOS), same(apple));
    });

    test('Cronet client on Android', () {
      expect(pick(TargetPlatform.android), same(cronet));
    });

    test('Android falls back to the dart:io client when Cronet fails', () {
      final client = createPlatformHttpClient(
        platform: TargetPlatform.android,
        android: () => throw StateError('no Play Services'),
        fallback: () => fallback,
      );
      expect(client, same(fallback));
    });

    test('dart:io client on Windows, Linux and Fuchsia', () {
      expect(pick(TargetPlatform.windows), same(fallback));
      expect(pick(TargetPlatform.linux), same(fallback));
      expect(pick(TargetPlatform.fuchsia), same(fallback));
    });

    test(
      'the fallback client does not follow redirects when told not to',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) {
          request.response
            ..statusCode = 302
            ..headers.set('location', 'http://127.0.0.1:1/elsewhere')
            ..close();
        });
        final client = createPlatformHttpClient(platform: TargetPlatform.linux);
        addTearDown(client.close);

        final request = http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:${server.port}/'),
        )..followRedirects = false;
        final response = await http.Response.fromStream(
          await client.send(request),
        );

        expect(response.statusCode, 302);
        expect(response.headers['location'], 'http://127.0.0.1:1/elsewhere');
      },
    );
  });

  group('closeQuietly', () {
    test('closes the client', () {
      final client = _CloseCounting();
      closeQuietly(client);
      expect(client.closed, 1);
    });

    test('a client that throws on close does not crash the teardown', () {
      expect(() => closeQuietly(_ThrowingClose()), returnsNormally);
    });

    test('disposing a container does not crash when the client throws', () {
      final provider = Provider<http.Client>((ref) {
        final client = _ThrowingClose();
        ref.onDispose(() => closeQuietly(client));
        return client;
      });
      final container = ProviderContainer()..read(provider);
      expect(container.dispose, returnsNormally);
    });
  });

  group('appleSessionConfiguration', () {
    test('cookies are off both ways and nothing is cached', () {
      final config = appleSessionConfiguration();
      expect(config.httpShouldSetCookies, isFalse);
      expect(
        config.httpCookieAcceptPolicy,
        NSHTTPCookieAcceptPolicy.NSHTTPCookieAcceptPolicyNever,
      );
      expect(config.cache, isNull);
      // Needs the Objective-C runtime: macOS hosts only (CI runs on Linux).
    }, skip: Platform.isMacOS ? false : 'needs the macOS Objective-C runtime');
  });

  group('useAudioProxyForHeaders', () {
    test('native player sends the headers on Apple platforms and Android', () {
      for (final p in [
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.android,
      ]) {
        expect(useAudioProxyForHeaders(platform: p), isFalse, reason: '$p');
      }
    });

    test('Windows and Linux keep the proxy', () {
      expect(useAudioProxyForHeaders(platform: TargetPlatform.windows), isTrue);
      expect(useAudioProxyForHeaders(platform: TargetPlatform.linux), isTrue);
    });
  });
}

class _CloseCounting extends http.BaseClient {
  int closed = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw UnimplementedError();

  @override
  void close() => closed++;
}

class _ThrowingClose extends _CloseCounting {
  @override
  void close() => throw StateError('cannot close with running requests');
}
