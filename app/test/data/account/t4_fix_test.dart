import 'dart:async';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  group('https only', () {
    test('every account operation refuses http before any request', () async {
      var sends = 0;
      final h = Harness(
        MockClient((_) async {
          sends++;
          return http.Response('', 204);
        }),
        session: storedSession(expires: epoch),
        baseUrl: 'http://192.168.1.10:8080',
      );
      final kinds = [
        await failureOf(() => h.repository.requestCode('a@b.co', 'en')),
        await failureOf(() => h.repository.signIn('a@b.co', '123456')),
        await failureOf(h.auth.accessToken),
        await failureOf(h.repository.deleteAccount),
      ];
      expect(kinds, everyElement(AccountFailureKind.accountsUnavailable));
      expect(sends, 0);
      expect(h.store.clears, 0);
    });

    test('only https URLs are usable, http only with the debug opt-in', () {
      bool usable(String? url, {bool cleartext = false}) =>
          AccountApi.isUsableBase(
            url == null ? null : Uri.tryParse(url),
            allowCleartext: cleartext,
          );
      expect(usable('https://api.example.com'), isTrue);
      expect(usable('HTTPS://api.example.com/base'), isTrue);
      expect(usable('http://api.example.com'), isFalse);
      expect(usable('http://api.example.com', cleartext: true), isTrue);
      expect(usable('ftp://api.example.com', cleartext: true), isFalse);
      expect(usable('https://'), isFalse);
      expect(usable(''), isFalse);
      expect(usable(null), isFalse);
    });

    test('with the opt-in an http base URL works', () async {
      final api = AccountApi(
        baseUrl: Uri.parse('http://10.0.0.2:8080'),
        client: MockClient((_) async => http.Response('', 202)),
        userAgent: 'BlackholeCast/test',
        allowCleartext: true,
      );
      await api.requestCode(const CodeRequest(email: 'a@b.co'));
    });
  });

  group('sessions', () {
    test('a refusal that arrives after a sign-out changes nothing', () async {
      final reply = Completer<http.Response>();
      final started = Completer<void>();
      final h = Harness(
        MockClient((request) {
          if (request.url.path == '/v1/auth/refresh') {
            started.complete();
            return reply.future;
          }
          return Future.value(http.Response('', 204));
        }),
        session: storedSession(expires: epoch),
      );
      final pending = failureOf(h.auth.accessToken);
      await started.future;
      await h.repository.signOut();
      final clears = h.store.clears;
      reply.complete(errorResponse(401, 'invalid_refresh_token'));
      expect(await pending, AccountFailureKind.notSignedIn);
      expect(h.store.clears, clears);
    });

    test(
      'a refresh of an older session cannot overwrite a new sign-in',
      () async {
        final reply = Completer<http.Response>();
        final started = Completer<void>();
        final h = Harness(
          MockClient((request) {
            switch (request.url.path) {
              case '/v1/auth/refresh':
                started.complete();
                return reply.future;
              case '/v1/auth/token':
                return Future.value(
                  jsonResponse(
                    200,
                    tokenJson(access: 'new-access', refresh: 'new-refresh'),
                  ),
                );
            }
            return Future.value(http.Response('', 204));
          }),
          session: storedSession(expires: epoch),
        );
        final pending = failureOf(h.auth.accessToken);
        await started.future;
        await h.repository.signIn('ana@example.com', '123456');
        reply.complete(
          jsonResponse(
            200,
            tokenJson(access: 'old-2', refresh: 'old-refresh-2'),
          ),
        );
        expect(await pending, AccountFailureKind.notSignedIn);
        expect(h.store.session!.refreshToken, 'new-refresh');
      },
    );

    test(
      'sign-out deletes the tokens even when the keychain was unreadable',
      () async {
        final h = Harness(
          MockClient((_) async => http.Response('', 204)),
          session: storedSession(),
        );
        h.store.failReads = true;
        await h.repository.signOut();
        expect(h.store.session, isNull);
        expect(h.store.clears, 1);
      },
    );

    test(
      'an unsaved rotation is not handed out and is saved without a request',
      () async {
        var requests = 0;
        final h = Harness(
          MockClient((_) async {
            requests++;
            return jsonResponse(
              200,
              tokenJson(access: 'access-2', refresh: 'refresh-2'),
            );
          }),
          session: storedSession(expires: epoch),
        );
        h.store.failWrites = true;
        expect(await failureOf(h.auth.accessToken), AccountFailureKind.unknown);
        // Still failing: nothing is handed out, nothing is requested.
        expect(await failureOf(h.auth.accessToken), AccountFailureKind.unknown);
        expect(requests, 1);
        expect(h.store.session!.refreshToken, 'refresh-1');
        h.store.failWrites = false;
        expect(await h.auth.accessToken(), 'access-2');
        expect(requests, 1);
      },
    );

    test('an ordinary caller still signs out on a refused refresh', () async {
      final h = Harness(
        MockClient((_) async => errorResponse(401, 'invalid_refresh_token')),
        session: storedSession(expires: epoch),
      );
      expect(
        await failureOf(h.auth.accessToken),
        AccountFailureKind.notSignedIn,
      );
      expect(h.store.session, isNull);
    });

    test('a delete that is refused keeps the tokens and the state', () async {
      final h = Harness(
        MockClient((_) async => errorResponse(401, 'invalid_refresh_token')),
        session: storedSession(expires: epoch),
      );
      expect(
        await failureOf(h.repository.deleteAccount),
        AccountFailureKind.notSignedIn,
      );
      expect(
        await h.repository.watch().first,
        const SignedIn(email: 'ana@example.com'),
      );
    });
  });

  group('mapping', () {
    test('a malformed code never reaches the server', () async {
      var requests = 0;
      final h = Harness(
        MockClient((_) async {
          requests++;
          return jsonResponse(200, tokenJson());
        }),
      );
      for (final bad in ['', '12345', '1234567', '12345a', '12 456']) {
        expect(
          await failureOf(() => h.repository.signIn('a@b.co', bad)),
          AccountFailureKind.invalidCode,
          reason: bad,
        );
      }
      expect(requests, 0);
    });

    test('a 429 is a rate limit whatever its body says', () async {
      final answers = <http.Response>[
        http.Response('slow down', 429, headers: {'retry-after': '7'}),
        errorResponse(429, 'something_else', headers: {'retry-after': '7'}),
      ];
      for (final answer in answers) {
        final h = Harness(MockClient((_) async => answer));
        final e = await exceptionOf(
          () => h.repository.requestCode('a@b.co', 'en'),
        );
        expect(e.kind, AccountFailureKind.rateLimited);
        expect(e.retryAfter, const Duration(seconds: 7));
      }
      final h = Harness(MockClient((_) async => http.Response('', 429)));
      final e = await exceptionOf(
        () => h.repository.signIn('a@b.co', '123456'),
      );
      expect(e.kind, AccountFailureKind.rateLimited);
      expect(e.retryAfter, const Duration(seconds: 60));
    });
  });
}
