// Review follow-ups A1 to A5 (S2 of odd/tasks/review-followups.md): the sync
// rate limit and the two kinds of 401, the credentials race, a sign-in
// cancelled during the keychain write and a sign-out whose keychain delete
// fails.
import 'dart:async';
import 'dart:io' show HttpDate;

import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_account_token_store.dart';
import 'account_test_support.dart';

void main() {
  Future<SyncException> syncFailure(Harness h) async {
    try {
      await h.api.sync('tok', const SyncRequest());
    } on SyncException catch (e) {
      return e;
    }
    throw StateError('expected SyncException');
  }

  group('A1: sync 429 carries Retry-After', () {
    test('the delay is in the exception', () async {
      final h = Harness(
        MockClient(
          (_) async => errorResponse(
            429,
            'rate_limited',
            headers: {'retry-after': '90'},
          ),
        ),
      );
      final e = await syncFailure(h);
      expect(e.kind, SyncFailureKind.rateLimited);
      expect(e.retryAfter, const Duration(seconds: 90));
      expect(e.retryable, isTrue);
    });

    test('a missing or unusable header falls back to 60 seconds', () async {
      for (final headers in [
        <String, String>{},
        {'retry-after': 'soon'},
        {'retry-after': '0'},
      ]) {
        final h = Harness(
          MockClient((_) async => errorResponse(429, 'x', headers: headers)),
        );
        expect((await syncFailure(h)).retryAfter, const Duration(seconds: 60));
      }
    });

    test('a delay over one hour waits one hour', () async {
      for (final value in ['3601', '86400', '99999999999999999999']) {
        final h = Harness(
          MockClient(
            (_) async =>
                errorResponse(429, 'x', headers: {'retry-after': value}),
          ),
        );
        expect((await syncFailure(h)).retryAfter, const Duration(hours: 1));
      }
    });

    test('one hour exactly is kept', () async {
      final h = Harness(
        MockClient(
          (_) async =>
              errorResponse(429, 'x', headers: {'retry-after': '3600'}),
        ),
      );
      expect((await syncFailure(h)).retryAfter, const Duration(hours: 1));
    });

    test('zero-padded, padded and HTTP-date values parse (RFC 9110)', () async {
      final soon = HttpDate.format(
        DateTime.now().toUtc().add(const Duration(seconds: 120)),
      );
      final past = HttpDate.format(
        DateTime.now().toUtc().subtract(const Duration(hours: 1)),
      );
      final far = HttpDate.format(
        DateTime.now().toUtc().add(const Duration(days: 2)),
      );
      final cases = <String, Matcher>{
        '0030': equals(const Duration(seconds: 30)),
        '0000000000030': equals(const Duration(seconds: 30)),
        '  45 ': equals(const Duration(seconds: 45)),
        '\t7\t': equals(const Duration(seconds: 7)),
        soon: allOf(
          greaterThan(const Duration(seconds: 100)),
          lessThanOrEqualTo(const Duration(seconds: 121)),
        ),
        past: equals(const Duration(seconds: 60)),
        far: equals(const Duration(hours: 1)),
        '-5': equals(const Duration(seconds: 60)),
        '1.5': equals(const Duration(seconds: 60)),
        'Thu, 99 Foo 2026': equals(const Duration(seconds: 60)),
      };
      for (final e in cases.entries) {
        final h = Harness(
          MockClient(
            (_) async =>
                errorResponse(429, 'x', headers: {'retry-after': e.key}),
          ),
        );
        expect((await syncFailure(h)).retryAfter, e.value, reason: e.key);
      }
    });

    test('other failures carry no delay', () async {
      final h = Harness(MockClient((_) async => errorResponse(500, 'x')));
      expect((await syncFailure(h)).retryAfter, isNull);
    });
  });

  group('A2: sync 401 by cause', () {
    http.Response refused(String message) => jsonResponse(401, {
      'error': {'code': 'unauthorized', 'message': message},
    });

    test('an app-token 401 is a server failure, not unauthorized', () async {
      final h = Harness(
        MockClient((_) async => refused('missing or invalid app token')),
      );
      final e = await syncFailure(h);
      expect(e.kind, SyncFailureKind.server);
      expect(e.retryable, isTrue);
    });

    test('a bearer 401 stays unauthorized', () async {
      final h = Harness(
        MockClient((_) async => refused('missing or invalid access token')),
      );
      expect((await syncFailure(h)).kind, SyncFailureKind.unauthorized);
    });

    test('an app-token 401 never refreshes or signs out', () async {
      final paths = <String>[];
      final h = Harness(
        MockClient((request) async {
          paths.add(request.url.path);
          return refused('missing or invalid app token');
        }),
        session: storedSession(),
      );
      await syncFailure(h);
      expect(paths, ['/v1/sync']);
      expect(h.store.session, isNotNull);
      expect(h.store.clears, 0);
    });
  });

  group('A3: credentials() and a session that changed', () {
    Harness expired(Completer<http.Response> refresh) => Harness(
      MockClient((request) async {
        if (request.url.path == '/v1/auth/refresh') return refresh.future;
        return http.Response('', 204);
      }),
      session: storedSession(expires: epoch.subtract(const Duration(hours: 1))),
    );

    test('a sign-in meanwhile is sessionChanged, not notSignedIn', () async {
      final refresh = Completer<http.Response>();
      final h = expired(refresh);
      final result = failureOf(h.auth.credentials);
      await pumpEventQueue();
      await h.auth.signedIn(TokenResponse.fromJson(tokenJson(refresh: 'r2')));
      refresh.complete(jsonResponse(200, tokenJson(refresh: 'r3')));
      expect(await result, AccountFailureKind.sessionChanged);
      expect(h.store.session!.refreshToken, 'r2');
    });

    test('a sign-out meanwhile is still notSignedIn', () async {
      final refresh = Completer<http.Response>();
      final h = expired(refresh);
      final result = failureOf(h.auth.credentials);
      await pumpEventQueue();
      await h.auth.signOutLocally();
      refresh.complete(jsonResponse(200, tokenJson(refresh: 'r3')));
      expect(await result, AccountFailureKind.notSignedIn);
    });

    test('no session is notSignedIn', () async {
      final h = Harness(MockClient((_) async => http.Response('', 204)));
      expect(
        await failureOf(h.auth.credentials),
        AccountFailureKind.notSignedIn,
      );
    });
  });

  group('A4: sign-in cancelled during the keychain write', () {
    Harness signingIn(
      FakeAccountTokenStore store,
      SignInCancellation cancellation,
      List<String> paths, {
      void Function(int writes)? onWrite,
    }) {
      var writes = 0;
      store.onWrite = () async {
        writes++;
        onWrite?.call(writes);
        if (writes == 1) cancellation.cancel();
      };
      return Harness(
        MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/v1/auth/token') {
            return jsonResponse(200, tokenJson(refresh: 'new'));
          }
          return http.Response('', 204);
        }),
        store: store,
      );
    }

    Future<AccountFailureKind> cancelledSignIn(
      Harness h,
      SignInCancellation c,
    ) => failureOf(
      () => h.repository.signIn('ana@example.com', '123456', cancellation: c),
    );

    test('restores the session it replaced', () async {
      final store = FakeAccountTokenStore(
        storedSession(refresh: 'old').withOrigin('https://10.0.0.2:8080'),
      );
      final c = SignInCancellation();
      final h = signingIn(store, c, []);
      expect(await cancelledSignIn(h, c), AccountFailureKind.cancelled);
      expect(store.session!.refreshToken, 'old');
      expect(store.discarded, isNull);
      expect(await h.repository.watch().first, isA<SignedIn>());
    });

    test(
      'a failed restore is recorded: the next start is signed out',
      () async {
        final store = FakeAccountTokenStore(
          storedSession(refresh: 'old').withOrigin('https://10.0.0.2:8080'),
        );
        final c = SignInCancellation();
        final h = signingIn(
          store,
          c,
          [],
          onWrite: (n) {
            if (n == 2) store.failWrites = true;
          },
        );
        expect(await cancelledSignIn(h, c), AccountFailureKind.cancelled);
        // The restore failed, so the cancelled session is deleted instead.
        expect(store.session, isNull);
        expect(store.discarded, isNull);
        store.failWrites = false;
        final next = Harness(
          MockClient((_) async => http.Response('', 204)),
          store: store,
        );
        expect(await next.repository.watch().first, const SignedOut());
        expect(
          await failureOf(next.auth.credentials),
          AccountFailureKind.notSignedIn,
        );
      },
    );

    test(
      'restore and delete both failing record the cancelled session',
      () async {
        final store = FakeAccountTokenStore(
          storedSession(refresh: 'old').withOrigin('https://10.0.0.2:8080'),
        );
        final c = SignInCancellation();
        final h = signingIn(
          store,
          c,
          [],
          onWrite: (n) {
            if (n == 2) {
              store.failWrites = true;
              store.failClears = true;
            }
          },
        );
        expect(await cancelledSignIn(h, c), AccountFailureKind.cancelled);
        expect(store.session!.refreshToken, 'new');
        expect(store.discarded, 'new');
        store.failWrites = false;
        store.failClears = false;
        final next = Harness(
          MockClient((_) async => http.Response('', 204)),
          store: store,
        );
        expect(await next.repository.watch().first, const SignedOut());
      },
    );

    test('a failed delete is recorded: the next start is signed out', () async {
      final store = FakeAccountTokenStore();
      final c = SignInCancellation();
      final h = signingIn(
        store,
        c,
        [],
        onWrite: (n) => store.failClears = true,
      );
      expect(await cancelledSignIn(h, c), AccountFailureKind.cancelled);
      expect(store.session!.refreshToken, 'new');
      expect(store.discarded, 'new');
      final next = Harness(
        MockClient((_) async => http.Response('', 204)),
        store: store,
      );
      expect(await next.repository.watch().first, const SignedOut());
    });

    test('a discarded session is deleted again at the next start', () async {
      final store = FakeAccountTokenStore()..discarded = 'new';
      store.session = storedSession(refresh: 'new')
          .withOrigin('https://10.0.0.2:8080');
      final h = Harness(
        MockClient((_) async => http.Response('', 204)),
        store: store,
      );
      expect(await h.repository.watch().first, const SignedOut());
      expect(store.session, isNull);
    });

    test('a different session is not mistaken for the discarded one', () async {
      final store = FakeAccountTokenStore()..discarded = 'new';
      store.session = storedSession(refresh: 'other')
          .withOrigin('https://10.0.0.2:8080');
      final h = Harness(
        MockClient((_) async => http.Response('', 204)),
        store: store,
      );
      expect(await h.repository.watch().first, isA<SignedIn>());
    });
  });

  group('A5: sign-out when the keychain delete fails', () {
    test('still revokes on the server and reports the failure', () async {
      final paths = <String>[];
      final bearers = <String?>[];
      final h = Harness(
        MockClient((request) async {
          paths.add(request.url.path);
          bearers.add(request.headers['Authorization']);
          return http.Response('', 204);
        }),
        session: storedSession(),
      );
      h.store.failClears = true;
      expect(await failureOf(h.repository.signOut), AccountFailureKind.unknown);
      expect(paths, ['/v1/auth/logout']);
      expect(bearers.single, 'Bearer access-1');
      expect(h.store.session, isNotNull);
    });

    test('a working keychain signs out as before', () async {
      final paths = <String>[];
      final h = Harness(
        MockClient((request) async {
          paths.add(request.url.path);
          return http.Response('', 204);
        }),
        session: storedSession(),
      );
      await h.repository.signOut();
      expect(paths, ['/v1/auth/logout']);
      expect(h.store.session, isNull);
    });
  });
}
