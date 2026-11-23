import 'dart:async';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/data/account/secure_account_token_store.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

/// The advisories of the T4 review that T5 folds in (L12): cancelling a
/// pending sign-in, signing out locally first, a delete whose answer was
/// lost, binding the session to its API origin, and a keychain that cannot be
/// read.
void main() {
  group('Back cancels a pending sign-in (R1-002)', () {
    test(
      'a cancelled sign-in saves no session and revokes the one it got',
      () async {
        final answer = Completer<http.Response>();
        final seen = <String>[];
        final bearers = <String?>[];
        final h = Harness(
          MockClient((request) async {
            seen.add('${request.method} ${request.url.path}');
            bearers.add(request.headers['Authorization']);
            if (request.url.path == '/v1/auth/token') return answer.future;
            return http.Response('', 204);
          }),
        );
        final cancellation = SignInCancellation();
        final result = exceptionOf(
          () => h.repository.signIn(
            'ana@example.com',
            '123456',
            cancellation: cancellation,
          ),
        );
        await pumpEventQueue();
        cancellation.cancel();
        answer.complete(jsonResponse(200, tokenJson()));
        expect((await result).kind, AccountFailureKind.cancelled);
        await pumpEventQueue();
        expect(h.store.session, isNull);
        expect(h.store.writes, 0);
        expect(await h.repository.watch().first, const SignedOut());
        expect(seen, ['POST /v1/auth/token', 'POST /v1/auth/logout']);
        expect(bearers.last, 'Bearer access-1');
      },
    );

    test('a sign-in that was not cancelled stores the session', () async {
      final h = Harness(
        MockClient((_) async => jsonResponse(200, tokenJson())),
      );
      await h.repository.signIn(
        'ana@example.com',
        '123456',
        cancellation: SignInCancellation(),
      );
      expect(h.store.session!.accessToken, 'access-1');
      expect(
        await h.repository.watch().first,
        const SignedIn(email: 'ana@example.com'),
      );
    });

    test('cancelling before the answer arrives still saves nothing', () async {
      final h = Harness(
        MockClient((_) async => jsonResponse(200, tokenJson())),
      );
      final cancellation = SignInCancellation()..cancel();
      await expectLater(
        h.repository.signIn(
          'ana@example.com',
          '123456',
          cancellation: cancellation,
        ),
        throwsA(isA<AccountException>()),
      );
      expect(h.store.session, isNull);
    });
  });

  group('sign-out signs out locally first (R3-001, R4-003)', () {
    test(
      'the tokens are gone and SignedOut is out before logout is sent',
      () async {
        StoredSessionSnapshot? atRequest;
        late Harness h;
        h = Harness(
          MockClient((request) async {
            atRequest = StoredSessionSnapshot(h.store.session == null);
            return http.Response('', 204);
          }),
          session: storedSession(),
        );
        final states = <AccountState>[];
        final sub = h.repository.watch().listen(states.add);
        addTearDown(sub.cancel);
        await pumpEventQueue();
        await h.repository.signOut();
        expect(atRequest!.tokensGone, isTrue);
        expect(states.last, const SignedOut());
      },
    );

    test(
      'a logout that never answers does not hold sign-out for 10 s',
      () async {
        final h = Harness(
          MockClient((_) => Completer<http.Response>().future),
          session: storedSession(),
          logoutTimeout: const Duration(milliseconds: 50),
        );
        final watch = Stopwatch()..start();
        await h.repository.signOut();
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
        expect(h.store.session, isNull);
        expect(await h.repository.watch().first, const SignedOut());
      },
    );

    test(
      'when the keychain cannot delete, it stays signed in (the server logout '
      'is still attempted, A5)',
      () async {
        var requests = 0;
        final h = Harness(
          MockClient((_) async {
            requests++;
            return http.Response('', 204);
          }),
          session: storedSession(),
        );
        h.store.failClears = true;
        expect(
          await failureOf(h.repository.signOut),
          AccountFailureKind.unknown,
        );
        expect(requests, 1);
        expect(h.store.session, isNotNull);
      },
    );
  });

  group('the session belongs to the API it came from (R1-001)', () {
    test('the origin of an API is scheme, host, port and path', () {
      AccountApi api(String url) => AccountApi(
        baseUrl: Uri.parse(url),
        client: MockClient((_) async => http.Response('', 500)),
        userAgent: 'test',
      );
      expect(api('https://Example.com').origin, 'https://example.com:443');
      expect(
        api('https://example.com:8443/api/').origin,
        'https://example.com:8443/api',
      );
      expect(api('http://10.0.0.2:8080').origin, 'http://10.0.0.2:8080');
    });

    test(
      'a session from another origin reads as signed out and is never sent',
      () async {
        var requests = 0;
        final h = Harness(
          MockClient((_) async {
            requests++;
            return http.Response('', 500);
          }),
          session: storedSession(origin: 'https://other.example.com:443'),
        );
        expect(await h.repository.watch().first, const SignedOut());
        expect(
          await failureOf(() => h.auth.accessToken()),
          AccountFailureKind.notSignedIn,
        );
        expect(await h.auth.currentAccessToken(), isNull);
        await h.repository.signOut();
        expect(requests, 0, reason: 'no logout with foreign tokens either');
      },
    );

    test(
      'and its tokens stay in the keychain until a sign-in replaces them',
      () async {
        final h = Harness(
          MockClient((_) async => jsonResponse(200, tokenJson(access: 'new'))),
          session: storedSession(origin: 'https://other.example.com:443'),
        );
        await h.auth.watch().first;
        expect(h.store.clears, 0);
        expect(h.store.session!.accessToken, 'access-1');
        await h.repository.signIn('ana@example.com', '123456');
        expect(h.store.session!.accessToken, 'new');
        expect(h.store.session!.origin, h.api.origin);
      },
    );

    test(
      'a session without an origin (stored by an older build) is not trusted',
      () async {
        final h = Harness(
          MockClient((_) async => http.Response('', 500)),
          session: storedSession(origin: ''),
        );
        expect(await h.repository.watch().first, const SignedOut());
      },
    );

    test('a sign-in stores the origin it came from', () async {
      final h = Harness(
        MockClient((_) async => jsonResponse(200, tokenJson())),
      );
      await h.repository.signIn('ana@example.com', '123456');
      expect(h.store.session!.origin, 'https://10.0.0.2:8080');
    });

    test('a refresh keeps the origin', () async {
      final h = Harness(
        MockClient(
          (_) async => jsonResponse(200, tokenJson(access: 'access-2')),
        ),
        session: storedSession(expires: epoch),
      );
      expect(await h.auth.accessToken(), 'access-2');
      expect(h.store.session!.origin, h.api.origin);
    });

    test('the keychain value round-trips the origin', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = SecureAccountTokenStore(const FlutterSecureStorage());
      await store.write(storedSession(origin: 'https://example.com:443'));
      expect((await store.read())!.origin, 'https://example.com:443');
    });

    test(
      'a value written by an older build reads with an empty origin',
      () async {
        FlutterSecureStorage.setMockInitialValues({
          'account:session':
              '{"a":"x","x":1,"r":"y","i":"u1","e":"ana@example.com"}',
        });
        final store = SecureAccountTokenStore(const FlutterSecureStorage());
        expect((await store.read())!.origin, '');
      },
    );
  });

  group('an unreadable keychain is not "signed out" (R3-002)', () {
    test('the state says it cannot be read, and nothing is deleted', () async {
      final h = Harness(
        MockClient((_) async => http.Response('', 500)),
        session: storedSession(),
      );
      h.store.failReads = true;
      expect(await h.repository.watch().first, const AccountUnreadable());
      expect(h.store.clears, 0);
    });

    test('a later read that works publishes the real state', () async {
      final h = Harness(
        MockClient((_) async => http.Response('', 500)),
        session: storedSession(),
      );
      h.store.failReads = true;
      final states = <AccountState>[];
      final sub = h.repository.watch().listen(states.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(states, [const AccountUnreadable()]);
      h.store.failReads = false;
      expect(await h.auth.accessToken(), 'access-1');
      await pumpEventQueue();
      expect(states.last, const SignedIn(email: 'ana@example.com'));
    });

    test('a later read that finds nothing publishes signed out', () async {
      final h = Harness(MockClient((_) async => http.Response('', 500)));
      h.store.failReads = true;
      final states = <AccountState>[];
      final sub = h.repository.watch().listen(states.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      h.store.failReads = false;
      await h.auth.accessToken().then((_) {}, onError: (Object _) {});
      await pumpEventQueue();
      expect(states, [const AccountUnreadable(), const SignedOut()]);
    });

    test(
      'a token request fails as unknown (retryable), not as signed out',
      () async {
        final h = Harness(
          MockClient((_) async => http.Response('', 500)),
          session: storedSession(),
        );
        h.store.failReads = true;
        expect(
          await failureOf(() => h.auth.accessToken()),
          AccountFailureKind.unknown,
        );
      },
    );
  });
}

/// What the keychain held when a request arrived.
class StoredSessionSnapshot {
  const StoredSessionSnapshot(this.tokensGone);

  final bool tokensGone;
}
