// Deleting the account (L18): 204 signs out, a failure keeps the session, a
// dead session signs out with its own message, and every way of ending the
// session clears only the session that started the call.
import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_account_token_store.dart';
import 'account_test_support.dart';

http.Response refusedRefresh() => errorResponse(401, 'invalid_refresh_token');

void main() {
  test('204: signed out, and the account is reported deleted', () async {
    final h = Harness(
      MockClient((_) async => http.Response('', 204)),
      session: storedSession(),
    );
    expect(await h.repository.deleteAccount(), DeleteAccountResult.deleted);
    expect(h.store.session, isNull);
    expect(await h.repository.watch().first, const SignedOut());
  });

  for (final (name, answer, kind)
      in <(String, http.Response Function(), AccountFailureKind)>[
        (
          'a 500',
          () => errorResponse(500, 'internal_error'),
          AccountFailureKind.unknown,
        ),
        (
          'a lost connection',
          () => throw http.ClientException('lost'),
          AccountFailureKind.network,
        ),
      ]) {
    test(
      '$name: the session is kept and the failure says it is unconfirmed',
      () async {
        final h = Harness(
          MockClient((_) async => answer()),
          session: storedSession(),
        );
        expect(await failureOf(h.repository.deleteAccount), kind);
        expect(h.store.session, isNotNull);
        expect(
          await h.repository.watch().first,
          const SignedIn(email: 'ana@example.com'),
        );
        expect(h.store.session!.refreshToken, 'refresh-1');
      },
    );
  }

  group('a dead session', () {
    test(
      'a bearer 401 and a refused refresh: signed out, and told so',
      () async {
        final seen = <String>[];
        final h = Harness(
          MockClient((request) async {
            seen.add('${request.method} ${request.url.path}');
            return request.url.path == '/v1/auth/refresh'
                ? refusedRefresh()
                : bearer401();
          }),
          session: storedSession(),
        );
        expect(
          await h.repository.deleteAccount(),
          DeleteAccountResult.sessionEnded,
        );
        expect(seen, ['DELETE /v1/account', 'POST /v1/auth/refresh']);
        expect(h.store.session, isNull);
        expect(await h.repository.watch().first, const SignedOut());
      },
    );

    test(
      'an expired access token and a refused refresh: no DELETE is sent',
      () async {
        final seen = <String>[];
        final h = Harness(
          MockClient((request) async {
            seen.add(request.url.path);
            return refusedRefresh();
          }),
          session: storedSession(expires: epoch),
        );
        expect(
          await h.repository.deleteAccount(),
          DeleteAccountResult.sessionEnded,
        );
        expect(seen, ['/v1/auth/refresh']);
        expect(h.store.session, isNull);
      },
    );

    test(
      'a bearer 401 but a working refresh: retried once with the new token',
      () async {
        final seen = <String>[];
        var deletes = 0;
        final h = Harness(
          MockClient((request) async {
            seen.add('${request.url.path} ${request.headers['Authorization']}');
            if (request.url.path == '/v1/auth/refresh') {
              return jsonResponse(
                200,
                tokenJson(access: 'access-2', refresh: 'refresh-2'),
              );
            }
            return ++deletes == 1 ? bearer401() : http.Response('', 204);
          }),
          session: storedSession(),
        );
        expect(await h.repository.deleteAccount(), DeleteAccountResult.deleted);
        expect(seen, [
          '/v1/account Bearer access-1',
          '/v1/auth/refresh null',
          '/v1/account Bearer access-2',
        ]);
        expect(h.store.session, isNull);
      },
    );

    test(
      'a bearer 401 again after a working refresh is a failure, session kept',
      () async {
        final h = Harness(
          MockClient((request) async {
            if (request.url.path == '/v1/auth/refresh') {
              return jsonResponse(
                200,
                tokenJson(access: 'access-2', refresh: 'refresh-2'),
              );
            }
            return bearer401();
          }),
          session: storedSession(),
        );
        expect(
          await failureOf(h.repository.deleteAccount),
          AccountFailureKind.unknown,
        );
        expect(h.store.session!.refreshToken, 'refresh-2');
      },
    );

    test(
      'a bearer 401 and a refresh that cannot be reached: kept, network',
      () async {
        final h = Harness(
          MockClient((request) async {
            if (request.url.path == '/v1/auth/refresh') {
              throw http.ClientException('down');
            }
            return bearer401();
          }),
          session: storedSession(),
        );
        expect(
          await failureOf(h.repository.deleteAccount),
          AccountFailureKind.network,
        );
        expect(h.store.session, isNotNull);
      },
    );

    test(
      'the refresh-token envelope on the DELETE itself is not a dead session',
      () async {
        var refreshes = 0;
        final h = Harness(
          MockClient((request) async {
            if (request.url.path == '/v1/auth/refresh') refreshes++;
            return refusedRefresh();
          }),
          session: storedSession(),
        );
        expect(
          await failureOf(h.repository.deleteAccount),
          isNot(AccountFailureKind.notSignedIn),
        );
        expect(h.store.session, isNotNull);
        expect(refreshes, 0);
      },
    );

    for (final (message, code) in [
      ('something else', 'unauthorized'),
      ('missing or invalid access token.', 'unauthorized'),
      ('missing or invalid app token', 'unauthorized'),
      ('missing or invalid access token', 'forbidden'),
    ]) {
      test('a 401 saying "$message" ($code) is not a dead bearer', () async {
        var refreshes = 0;
        final h = Harness(
          MockClient((request) async {
            if (request.url.path == '/v1/auth/refresh') refreshes++;
            return jsonResponse(401, {
              'error': {'code': code, 'message': message},
            });
          }),
          session: storedSession(),
        );
        expect(await failureOf(h.repository.deleteAccount), isNotNull);
        expect(h.store.session, isNotNull);
        expect(refreshes, 0);
      });
    }
  });

  group('a replacement session is never touched', () {
    // The user signs out and in as another session while the call is open.
    Future<(Harness, FakeAccountTokenStore, List<String>)> reSignedIn(
      Future<http.Response> Function(http.Request request, Completer<void> gate)
      onDelete, {
      DateTime? expires,
    }) async {
      final store = FakeAccountTokenStore(storedSession(expires: expires));
      final seen = <String>[];
      final gate = Completer<void>();
      final h = Harness(
        MockClient((request) async {
          seen.add(
            '${request.method} ${request.url.path} ${request.headers['Authorization']}',
          );
          if (request.url.path == '/v1/auth/token') {
            return jsonResponse(
              200,
              tokenJson(access: 'access-b', refresh: 'refresh-b'),
            );
          }
          if (request.url.path == '/v1/auth/logout') {
            return http.Response('', 204);
          }
          return onDelete(request, gate);
        }),
        store: store,
      );
      return (h, store, seen);
    }

    test('a 204 arriving after a re-sign-in leaves the new session', () async {
      final reached = Completer<void>();
      late Completer<void> theGate;
      final (h, store, _) = await reSignedIn((request, gate) async {
        theGate = gate;
        reached.complete();
        await gate.future;
        return http.Response('', 204);
      });
      final delete = h.repository.deleteAccount();
      await reached.future;
      await h.repository.signOut();
      await h.repository.signIn('ana@example.com', '123456');
      theGate.complete();
      expect(await delete, DeleteAccountResult.deleted);
      expect(store.session!.refreshToken, 'refresh-b');
      expect(
        await h.repository.watch().first,
        const SignedIn(email: 'ana@example.com'),
      );
    });

    test(
      'a late bearer 401 after a re-sign-in: no refresh, the new session stays',
      () async {
        final reached = Completer<void>();
        late Completer<void> theGate;
        final (h, store, seen) = await reSignedIn((request, gate) async {
          theGate = gate;
          reached.complete();
          await gate.future;
          return bearer401();
        });
        final delete = h.repository.deleteAccount();
        await reached.future;
        await h.repository.signOut();
        await h.repository.signIn('ana@example.com', '123456');
        theGate.complete();
        expect(await delete, DeleteAccountResult.superseded);
        expect(store.session!.refreshToken, 'refresh-b');
        expect(seen.where((r) => r.contains('/v1/auth/refresh')), isEmpty);
        expect(
          await h.repository.watch().first,
          const SignedIn(email: 'ana@example.com'),
        );
      },
    );

    test(
      'a refresh refused after a re-sign-in leaves the new session',
      () async {
        final reached = Completer<void>();
        late Completer<void> theGate;
        final (h, store, _) = await reSignedIn((request, gate) async {
          theGate = gate;
          reached.complete();
          await gate.future;
          return refusedRefresh();
        }, expires: epoch);
        final delete = h.repository.deleteAccount();
        await reached.future;
        await h.repository.signOut();
        await h.repository.signIn('ana@example.com', '123456');
        theGate.complete();
        expect(await delete, DeleteAccountResult.superseded);
        expect(store.session!.refreshToken, 'refresh-b');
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
}
