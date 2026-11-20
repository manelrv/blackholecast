import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  test('sign-out wins over a refresh response still in flight', () async {
    final reply = Completer<http.Response>();
    final started = Completer<void>();
    final h = Harness(
      MockClient((request) {
        if (request.url.path == '/v1/auth/refresh') {
          started.complete();
          return reply.future;
        }
        expect(request.url.path, '/v1/auth/logout');
        return Future.value(errorResponse(401, 'unauthorized'));
      }),
      session: storedSession(expires: epoch),
    );
    final pending = h.auth.accessToken().then<Object>(
      (v) => v,
      onError: (Object error) => error,
    );
    await started.future;
    await h.repository.signOut();
    reply.complete(
      jsonResponse(200, tokenJson(access: 'access-2', refresh: 'refresh-2')),
    );
    final result = await pending;
    expect(h.store.session, isNull);
    expect(result, isA<AccountException>());
    expect(await h.auth.watch().first, const SignedOut());
  });

  test(
    'live watchers see a session recovered after a keychain read failure',
    () async {
      final h = Harness(
        MockClient((_) async => throw StateError('unexpected HTTP')),
        session: storedSession(),
      );
      h.store.failReads = true;
      final states = <AccountState>[];
      final sub = h.repository.watch().listen(states.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(states, [const SignedOut()]);
      expect(h.store.clears, 0);
      h.store.failReads = false;
      expect(await h.auth.accessToken(), 'access-1');
      await pumpEventQueue();
      expect(states.last, const SignedIn(email: 'ana@example.com'));
    },
  );

  test(
    'delete without server confirmation does not clear the keychain',
    () async {
      final h = Harness(
        MockClient((request) async {
          expect(request.url.path, '/v1/auth/refresh');
          return errorResponse(401, 'invalid_refresh_token');
        }),
        session: storedSession(expires: epoch),
      );
      expect(
        await failureOf(h.repository.deleteAccount),
        AccountFailureKind.notSignedIn,
      );
      expect(h.store.clears, 0);
      expect(h.store.session?.refreshToken, 'refresh-1');
    },
  );
}
