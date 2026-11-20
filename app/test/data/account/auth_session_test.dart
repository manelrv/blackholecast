import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  test('returns a valid access token without a request', () async {
    var requests = 0;
    final h = Harness(
      MockClient((_) async {
        requests++;
        return http.Response('', 500);
      }),
      session: storedSession(),
    );
    expect(await h.auth.accessToken(), 'access-1');
    expect(requests, 0);
  });

  test('refreshes at 60 seconds before expiry, not before', () async {
    var requests = 0;
    final h = Harness(
      MockClient((request) async {
        requests++;
        return jsonResponse(
          200,
          tokenJson(access: 'access-2', refresh: 'refresh-2'),
        );
      }),
      session: storedSession(expires: epoch.add(const Duration(seconds: 61))),
    );
    expect(await h.auth.accessToken(), 'access-1');
    expect(requests, 0);
    h.now = epoch.add(const Duration(seconds: 1)); // 60 s left
    expect(await h.auth.accessToken(), 'access-2');
    expect(requests, 1);
  });

  test('refresh sends the refresh token and stores the new pair', () async {
    late http.Request seen;
    final h = Harness(
      MockClient((request) async {
        seen = request;
        return jsonResponse(
          200,
          tokenJson(
            access: 'access-2',
            refresh: 'refresh-2',
            expires: epoch.add(const Duration(hours: 3)),
          ),
        );
      }),
      session: storedSession(
        expires: epoch.subtract(const Duration(minutes: 1)),
      ),
    );
    expect(await h.auth.accessToken(), 'access-2');
    expect(seen.url.path, '/v1/auth/refresh');
    expect(jsonDecode(seen.body), {'refresh_token': 'refresh-1'});
    expect(seen.headers['X-App-Token'], 'fake-app-token');
    expect(seen.followRedirects, isFalse);
    expect(h.store.session!.refreshToken, 'refresh-2');
    expect(
      h.store.session!.accessExpiresAt,
      epoch.add(const Duration(hours: 3)),
    );
    expect(await h.auth.accessToken(), 'access-2');
  });

  test('concurrent callers share one refresh', () async {
    var requests = 0;
    final gate = Completer<void>();
    final h = Harness(
      MockClient((request) async {
        requests++;
        await gate.future;
        return jsonResponse(
          200,
          tokenJson(access: 'access-2', refresh: 'refresh-2'),
        );
      }),
      session: storedSession(
        expires: epoch.subtract(const Duration(minutes: 1)),
      ),
    );
    final calls = [
      h.auth.accessToken(),
      h.auth.accessToken(),
      h.auth.accessToken(),
    ];
    await pumpEventQueue();
    gate.complete();
    expect(await Future.wait(calls), ['access-2', 'access-2', 'access-2']);
    expect(requests, 1);
  });

  test('a later refresh after a finished one is a new request', () async {
    var requests = 0;
    final h = Harness(
      MockClient((request) async {
        requests++;
        return jsonResponse(
          200,
          tokenJson(
            access: 'access-$requests',
            refresh: 'refresh-$requests',
            expires: epoch.add(const Duration(minutes: 30)),
          ),
        );
      }),
      session: storedSession(
        expires: epoch.subtract(const Duration(minutes: 1)),
      ),
    );
    expect(await h.auth.accessToken(), 'access-1');
    h.now = epoch.add(const Duration(hours: 1));
    expect(await h.auth.accessToken(), 'access-2');
    expect(requests, 2);
  });

  test('401 invalid_refresh_token signs out and deletes the tokens', () async {
    final h = Harness(
      MockClient((_) async => errorResponse(401, 'invalid_refresh_token')),
      session: storedSession(
        expires: epoch.subtract(const Duration(minutes: 1)),
      ),
    );
    final states = <AccountState>[];
    final sub = h.auth.watch().listen(states.add);
    await pumpEventQueue();
    expect(await failureOf(h.auth.accessToken), AccountFailureKind.notSignedIn);
    await pumpEventQueue();
    expect(h.store.session, isNull);
    expect(states, [
      const SignedIn(email: 'ana@example.com'),
      const SignedOut(),
    ]);
    expect(await failureOf(h.auth.accessToken), AccountFailureKind.notSignedIn);
    await sub.cancel();
  });

  test('every concurrent caller sees the sign-out', () async {
    final h = Harness(
      MockClient((_) async => errorResponse(401, 'invalid_refresh_token')),
      session: storedSession(
        expires: epoch.subtract(const Duration(minutes: 1)),
      ),
    );
    final results = await Future.wait([
      failureOf(h.auth.accessToken),
      failureOf(h.auth.accessToken),
    ]);
    expect(results, [
      AccountFailureKind.notSignedIn,
      AccountFailureKind.notSignedIn,
    ]);
  });

  test('a network failure keeps the tokens and the signed-in state', () async {
    var fail = true;
    final h = Harness(
      MockClient((_) async {
        if (fail) throw http.ClientException('down');
        return jsonResponse(
          200,
          tokenJson(access: 'access-2', refresh: 'refresh-2'),
        );
      }),
      session: storedSession(
        expires: epoch.subtract(const Duration(minutes: 1)),
      ),
    );
    expect(await failureOf(h.auth.accessToken), AccountFailureKind.network);
    expect(h.store.session!.refreshToken, 'refresh-1');
    expect(h.store.clears, 0);
    expect(
      await h.auth.watch().first,
      const SignedIn(email: 'ana@example.com'),
    );
    fail = false;
    expect(await h.auth.accessToken(), 'access-2');
  });

  test(
    'other failures (500, wrong app token, rate limit) keep the tokens',
    () async {
      final cases = <(http.Response, AccountFailureKind)>[
        (errorResponse(500, 'internal_error'), AccountFailureKind.unknown),
        (errorResponse(401, 'unauthorized'), AccountFailureKind.unknown),
        (errorResponse(429, 'rate_limited'), AccountFailureKind.rateLimited),
        (
          errorResponse(503, 'accounts_unavailable'),
          AccountFailureKind.accountsUnavailable,
        ),
      ];
      for (final (response, kind) in cases) {
        final h = Harness(
          MockClient((_) async => response),
          session: storedSession(
            expires: epoch.subtract(const Duration(minutes: 1)),
          ),
        );
        expect(await failureOf(h.auth.accessToken), kind);
        expect(h.store.session!.refreshToken, 'refresh-1');
        expect(h.store.clears, 0);
      }
    },
  );

  test('signed out: notSignedIn without a request', () async {
    var requests = 0;
    final h = Harness(
      MockClient((_) async {
        requests++;
        return http.Response('', 500);
      }),
    );
    expect(await failureOf(h.auth.accessToken), AccountFailureKind.notSignedIn);
    expect(requests, 0);
  });
}
