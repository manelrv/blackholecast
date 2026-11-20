import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  group('requestCode', () {
    test(
      'POSTs the normalized email and locale with the app headers',
      () async {
        late http.Request seen;
        final h = Harness(
          MockClient((request) async {
            seen = request;
            return http.Response('', 202);
          }),
        );
        await h.repository.requestCode('  Ana@Example.COM ', 'es');
        expect(seen.method, 'POST');
        expect(seen.url.toString(), 'https://10.0.0.2:8080/v1/auth/code');
        expect(jsonDecode(seen.body), {
          'email': 'ana@example.com',
          'locale': 'es',
        });
        expect(seen.headers['X-App-Token'], 'fake-app-token');
        expect(seen.headers['User-Agent'], 'BlackholeCast/test');
        expect(seen.headers['Content-Type'], startsWith('application/json'));
        expect(seen.followRedirects, isFalse);
      },
    );

    test('keeps a path prefix of the base URL', () async {
      late Uri seen;
      final h = Harness(
        MockClient((request) async {
          seen = request.url;
          return http.Response('', 202);
        }),
        baseUrl: 'https://example.com/api/',
      );
      await h.repository.requestCode('a@b.co', 'en');
      expect(seen.toString(), 'https://example.com/api/v1/auth/code');
    });

    test('omits X-App-Token without an app token', () async {
      late http.Request seen;
      final h = Harness(
        MockClient((request) async {
          seen = request;
          return http.Response('', 202);
        }),
        appToken: '',
      );
      await h.repository.requestCode('a@b.co', 'en');
      expect(seen.headers.containsKey('X-App-Token'), isFalse);
    });

    test('a malformed email fails without a request', () async {
      var requests = 0;
      final h = Harness(
        MockClient((request) async {
          requests++;
          return http.Response('', 202);
        }),
      );
      for (final bad in ['', 'ana', 'ana@', '@b.co', 'a b@c.co', 'a@b']) {
        expect(
          await failureOf(() => h.repository.requestCode(bad, 'en')),
          AccountFailureKind.invalidEmail,
          reason: bad,
        );
      }
      expect(requests, 0);
    });

    final cases = <String, (http.Response, AccountFailureKind)>{
      '400 invalid_request': (
        errorResponse(400, 'invalid_request'),
        AccountFailureKind.invalidEmail,
      ),
      '503 mail_unavailable': (
        errorResponse(503, 'mail_unavailable'),
        AccountFailureKind.mailUnavailable,
      ),
      '503 accounts_unavailable': (
        errorResponse(503, 'accounts_unavailable'),
        AccountFailureKind.accountsUnavailable,
      ),
      '503 mail_failed': (
        errorResponse(503, 'mail_failed'),
        AccountFailureKind.mailFailed,
      ),
      '502 mail_failed (servers before the 503 change)': (
        errorResponse(502, 'mail_failed'),
        AccountFailureKind.mailFailed,
      ),
      '429 rate_limited': (
        errorResponse(429, 'rate_limited'),
        AccountFailureKind.rateLimited,
      ),
      '401 unauthorized (wrong app token)': (
        errorResponse(401, 'unauthorized'),
        AccountFailureKind.unknown,
      ),
      '500 internal_error': (
        errorResponse(500, 'internal_error'),
        AccountFailureKind.unknown,
      ),
      '500 with a body that is not JSON': (
        http.Response('oops', 500),
        AccountFailureKind.unknown,
      ),
      '302 redirect (not followed)': (
        http.Response('', 302, headers: {'location': 'https://evil.example/'}),
        AccountFailureKind.unknown,
      ),
    };
    cases.forEach((name, expected) {
      test('$name → ${expected.$2.name}', () async {
        final h = Harness(MockClient((_) async => expected.$1));
        expect(
          await failureOf(() => h.repository.requestCode('a@b.co', 'en')),
          expected.$2,
        );
      });
    });

    test('429 carries Retry-After as retryAfter', () async {
      final h = Harness(
        MockClient(
          (_) async => errorResponse(
            429,
            'rate_limited',
            headers: {'retry-after': '42'},
          ),
        ),
      );
      final e = await exceptionOf(
        () => h.repository.requestCode('a@b.co', 'en'),
      );
      expect(e.retryAfter, const Duration(seconds: 42));
    });

    test('429 without a usable Retry-After waits 60 seconds', () async {
      for (final header in <Map<String, String>>[
        {},
        {'retry-after': 'soon'},
        {'retry-after': '0'},
      ]) {
        final h = Harness(
          MockClient(
            (_) async => errorResponse(429, 'rate_limited', headers: header),
          ),
        );
        final e = await exceptionOf(
          () => h.repository.requestCode('a@b.co', 'en'),
        );
        expect(e.retryAfter, const Duration(seconds: 60), reason: '$header');
      }
    });

    test('connection problems and timeouts are network failures', () async {
      final throwing = <Object>[
        http.ClientException('down'),
        const SocketException('down'),
      ];
      for (final error in throwing) {
        final h = Harness(MockClient((_) async => throw error));
        expect(
          await failureOf(() => h.repository.requestCode('a@b.co', 'en')),
          AccountFailureKind.network,
        );
      }
      final h = Harness(
        MockClient((_) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 20),
      );
      expect(
        await failureOf(() => h.repository.requestCode('a@b.co', 'en')),
        AccountFailureKind.network,
      );
    });
  });

  group('signIn', () {
    test(
      'POSTs the code and device name, stores the session, emits SignedIn',
      () async {
        late http.Request seen;
        final h = Harness(
          MockClient((request) async {
            seen = request;
            return jsonResponse(200, tokenJson());
          }),
        );
        final states = <AccountState>[];
        final sub = h.repository.watch().listen(states.add);
        await pumpEventQueue();
        await h.repository.signIn('Ana@Example.com', '123456');
        await pumpEventQueue();
        expect(seen.url.path, '/v1/auth/token');
        expect(jsonDecode(seen.body), {
          'email': 'ana@example.com',
          'code': '123456',
          'device_name': 'Android',
        });
        expect(seen.headers['X-App-Token'], 'fake-app-token');
        expect(seen.followRedirects, isFalse);
        final stored = h.store.session!;
        expect(stored.accessToken, 'access-1');
        expect(stored.refreshToken, 'refresh-1');
        expect(stored.accessExpiresAt, epoch.add(const Duration(hours: 1)));
        expect(stored.userId, 'u1');
        expect(stored.email, 'ana@example.com');
        expect(states, [
          const SignedOut(),
          const SignedIn(email: 'ana@example.com'),
        ]);
        await sub.cancel();
      },
    );

    final cases = <String, (http.Response, AccountFailureKind)>{
      '400 invalid_code': (
        errorResponse(400, 'invalid_code'),
        AccountFailureKind.invalidCode,
      ),
      '400 invalid_request': (
        errorResponse(400, 'invalid_request'),
        AccountFailureKind.invalidRequest,
      ),
      '400 code_expired': (
        errorResponse(400, 'code_expired'),
        AccountFailureKind.codeExpired,
      ),
      '429 too_many_attempts': (
        errorResponse(429, 'too_many_attempts'),
        AccountFailureKind.tooManyAttempts,
      ),
      '429 rate_limited': (
        errorResponse(429, 'rate_limited', headers: {'retry-after': '5'}),
        AccountFailureKind.rateLimited,
      ),
      '503 accounts_unavailable': (
        errorResponse(503, 'accounts_unavailable'),
        AccountFailureKind.accountsUnavailable,
      ),
      '500': (errorResponse(500, 'internal_error'), AccountFailureKind.unknown),
      '200 with an answer that does not match the API': (
        jsonResponse(200, {'access_token': 'x'}),
        AccountFailureKind.unknown,
      ),
      '200 with a body that is not JSON': (
        http.Response('hello', 200),
        AccountFailureKind.unknown,
      ),
    };
    cases.forEach((name, expected) {
      test('$name → ${expected.$2.name}, nothing stored', () async {
        final h = Harness(MockClient((_) async => expected.$1));
        expect(
          await failureOf(() => h.repository.signIn('a@b.co', '123456')),
          expected.$2,
        );
        expect(h.store.session, isNull);
        expect(h.store.writes, 0);
        expect(await h.repository.watch().first, const SignedOut());
      });
    });

    test(
      'a keychain that cannot be written fails and stays signed out',
      () async {
        final h = Harness(
          MockClient((_) async => jsonResponse(200, tokenJson())),
        );
        h.store.failWrites = true;
        expect(
          await failureOf(() => h.repository.signIn('a@b.co', '123456')),
          AccountFailureKind.unknown,
        );
        expect(await h.repository.watch().first, const SignedOut());
      },
    );

    test('a network failure fails and stays signed out', () async {
      final h = Harness(
        MockClient((_) async => throw http.ClientException('x')),
      );
      expect(
        await failureOf(() => h.repository.signIn('a@b.co', '123456')),
        AccountFailureKind.network,
      );
      expect(h.store.session, isNull);
    });
  });

  group('watch', () {
    test('starts signed out without a stored session', () async {
      final h = Harness(MockClient((_) async => http.Response('', 500)));
      expect(await h.repository.watch().first, const SignedOut());
    });

    test('starts signed in with a stored session', () async {
      final h = Harness(
        MockClient((_) async => http.Response('', 500)),
        session: storedSession(),
      );
      expect(
        await h.repository.watch().first,
        const SignedIn(email: 'ana@example.com'),
      );
    });

    test('an unreadable keychain reads as unreadable (not signed out) and keeps the tokens', () async {
      final h = Harness(
        MockClient((_) async => http.Response('', 500)),
        session: storedSession(),
      );
      h.store.failReads = true;
      expect(await h.repository.watch().first, const AccountUnreadable());
      expect(h.store.clears, 0);
      h.store.failReads = false;
      expect(
        await h.repository.watch().first,
        const SignedIn(email: 'ana@example.com'),
      );
    });
  });

  group('signOut', () {
    test(
      'POSTs logout with the bearer token, then deletes the tokens',
      () async {
        late http.Request seen;
        final h = Harness(
          MockClient((request) async {
            seen = request;
            return http.Response('', 204);
          }),
          session: storedSession(),
        );
        final states = <AccountState>[];
        final sub = h.repository.watch().listen(states.add);
        await pumpEventQueue();
        await h.repository.signOut();
        await pumpEventQueue();
        expect(seen.method, 'POST');
        expect(seen.url.path, '/v1/auth/logout');
        expect(seen.headers['Authorization'], 'Bearer access-1');
        expect(seen.headers['X-App-Token'], 'fake-app-token');
        expect(seen.followRedirects, isFalse);
        expect(h.store.session, isNull);
        expect(states.last, const SignedOut());
        await sub.cancel();
      },
    );

    test('deletes the tokens even when the server fails', () async {
      final answers = <http.Response Function()>[
        () => errorResponse(500, 'internal_error'),
        () => errorResponse(401, 'unauthorized'),
        () => throw http.ClientException('down'),
      ];
      for (final answer in answers) {
        final h = Harness(
          MockClient((_) async => answer()),
          session: storedSession(),
        );
        await h.repository.signOut();
        expect(h.store.session, isNull);
        expect(await h.repository.watch().first, const SignedOut());
      }
    });

    test('does not refresh an expired access token just to log out', () async {
      final paths = <String>[];
      final h = Harness(
        MockClient((request) async {
          paths.add(request.url.path);
          return http.Response('', 204);
        }),
        session: storedSession(
          expires: epoch.subtract(const Duration(minutes: 5)),
        ),
      );
      await h.repository.signOut();
      expect(paths, ['/v1/auth/logout']);
      expect(h.store.session, isNull);
    });

    test('signed out already: no request, still signed out', () async {
      var requests = 0;
      final h = Harness(
        MockClient((_) async {
          requests++;
          return http.Response('', 204);
        }),
      );
      await h.repository.signOut();
      expect(requests, 0);
    });

    test(
      'a keychain that cannot be cleared fails and stays signed in',
      () async {
        final h = Harness(
          MockClient((_) async => http.Response('', 204)),
          session: storedSession(),
        );
        h.store.failClears = true;
        expect(
          await failureOf(h.repository.signOut),
          AccountFailureKind.unknown,
        );
        expect(
          await h.repository.watch().first,
          const SignedIn(email: 'ana@example.com'),
        );
      },
    );
  });

  group('deleteAccount', () {
    test(
      'sends DELETE /v1/account with the bearer token, then deletes the tokens',
      () async {
        late http.Request seen;
        final h = Harness(
          MockClient((request) async {
            seen = request;
            return http.Response('', 204);
          }),
          session: storedSession(),
        );
        expect(await h.repository.deleteAccount(), DeleteAccountResult.deleted);
        expect(seen.method, 'DELETE');
        expect(seen.url.path, '/v1/account');
        expect(seen.headers['Authorization'], 'Bearer access-1');
        expect(seen.headers['X-App-Token'], 'fake-app-token');
        expect(seen.followRedirects, isFalse);
        expect(h.store.session, isNull);
        expect(await h.repository.watch().first, const SignedOut());
      },
    );

    test('refreshes an expired access token first', () async {
      final seen = <String>[];
      final h = Harness(
        MockClient((request) async {
          seen.add('${request.method} ${request.url.path}');
          if (request.url.path == '/v1/auth/refresh') {
            return jsonResponse(
              200,
              tokenJson(access: 'access-2', refresh: 'refresh-2'),
            );
          }
          expect(request.headers['Authorization'], 'Bearer access-2');
          return http.Response('', 204);
        }),
        session: storedSession(
          expires: epoch.subtract(const Duration(minutes: 1)),
        ),
      );
      await h.repository.deleteAccount();
      expect(seen, ['POST /v1/auth/refresh', 'DELETE /v1/account']);
    });

    final failures = <String, (http.Response Function(), AccountFailureKind)>{
      '500': (
        () => errorResponse(500, 'internal_error'),
        AccountFailureKind.unknown,
      ),
      '503': (
        () => errorResponse(503, 'accounts_unavailable'),
        AccountFailureKind.accountsUnavailable,
      ),
      // The refresh that follows a bearer 401 is refused as a plain 401 too,
      // which is not the refresh token being refused.
      '401': (() => bearer401(), AccountFailureKind.unknown),
      '401 app token': (() => appToken401(), AccountFailureKind.invalidRequest),
      '401 other': (
        () => errorResponse(401, 'unauthorized'),
        AccountFailureKind.invalidRequest,
      ),
      '429': (
        () => errorResponse(429, 'rate_limited'),
        AccountFailureKind.rateLimited,
      ),
      'network': (
        () => throw http.ClientException('down'),
        AccountFailureKind.network,
      ),
    };
    failures.forEach((name, expected) {
      test(
        '$name → ${expected.$2.name}; tokens kept, still signed in',
        () async {
          final h = Harness(
            MockClient((_) async => expected.$1()),
            session: storedSession(),
          );
          expect(await failureOf(h.repository.deleteAccount), expected.$2);
          expect(h.store.session, isNotNull);
          expect(
            await h.repository.watch().first,
            const SignedIn(email: 'ana@example.com'),
          );
        },
      );
    });

    test('signed out: notSignedIn without a request', () async {
      var requests = 0;
      final h = Harness(
        MockClient((_) async {
          requests++;
          return http.Response('', 204);
        }),
      );
      expect(
        await failureOf(h.repository.deleteAccount),
        AccountFailureKind.notSignedIn,
      );
      expect(requests, 0);
    });
  });
}
