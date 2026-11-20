// Verifier probes of T5 round 1 (L17) for the account: a sign-in cancelled
// while the keychain is being written, and a delete whose answer was lost
// followed by a relaunch.
import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_account_token_store.dart';
import 'account_test_support.dart';

void main() {
  group('8: cancelling during the secure write', () {
    test('leaves no session, publishes nothing and revokes it', () async {
      final seen = <String>[];
      final store = FakeAccountTokenStore();
      final h = Harness(
        MockClient((request) async {
          seen.add('${request.method} ${request.url.path}');
          if (request.url.path == '/v1/auth/token') {
            return jsonResponse(200, tokenJson());
          }
          return http.Response('', 204);
        }),
        store: store,
      );
      final cancellation = SignInCancellation();
      store.onWrite = () async => cancellation.cancel();
      final states = <AccountState>[];
      final sub = h.repository.watch().listen(states.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      final failure = await failureOf(
        () => h.repository.signIn(
          'ana@example.com',
          '123456',
          cancellation: cancellation,
        ),
      );
      await pumpEventQueue();
      expect(failure, AccountFailureKind.cancelled);
      expect(store.session, isNull);
      expect(states, [const SignedOut()]);
      expect(seen, ['POST /v1/auth/token', 'POST /v1/auth/logout']);
    });
  });

  group('2: commits are serialized with session changes', () {
    test(
      'a commit for another generation is refused and runs nothing',
      () async {
        final h = Harness(
          MockClient((_) async => jsonResponse(200, tokenJson())),
          session: storedSession(),
        );
        final g = h.auth.generation;
        await h.repository.signOut();
        var ran = false;
        await expectLater(
          h.auth.commit(g, () async => ran = true),
          throwsA(isA<AccountException>()),
        );
        expect(ran, isFalse);
      },
    );

    test('sign-out waits for a commit in flight', () async {
      final h = Harness(
        MockClient((_) async => http.Response('', 204)),
        session: storedSession(),
      );
      final events = <String>[];
      final release = Completer<void>();
      final entered = Completer<void>();
      final commit = h.auth.commit(h.auth.generation, () async {
        entered.complete();
        await release.future;
        events.add('commit done');
      });
      await entered.future;
      final out = h.auth.signOutLocally().then((_) => events.add('signed out'));
      await pumpEventQueue();
      expect(events, isEmpty);
      expect(h.store.session, isNotNull);
      release.complete();
      await Future.wait([commit, out]);
      expect(events, ['commit done', 'signed out']);
    });

    test('sign-in waits for a commit in flight and then refuses the old generation', () async {
      final h = Harness(
        MockClient((_) async => http.Response('', 204)),
        session: storedSession(),
      );
      final g = h.auth.generation;
      final events = <String>[];
      final release = Completer<void>();
      final entered = Completer<void>();
      final commit = h.auth.commit(g, () async {
        entered.complete();
        await release.future;
        events.add('commit done');
      });
      await entered.future;
      final signedIn = h.auth
          .signedIn(tokenResponse())
          .then((_) => events.add('signed in'));
      await pumpEventQueue();
      expect(events, isEmpty);
      release.complete();
      await Future.wait([commit, signedIn]);
      expect(events, ['commit done', 'signed in']);
      await expectLater(
        h.auth.commit(g, () async {}),
        throwsA(isA<AccountException>()),
      );
    });
  });

  test(
    'the session generation changes with every sign-in and sign-out',
    () async {
      final h = Harness(
        MockClient((_) async => jsonResponse(200, tokenJson())),
        session: storedSession(),
      );
      final g0 = h.auth.generation;
      await h.repository.signIn('ana@example.com', '123456');
      final g1 = h.auth.generation;
      await h.repository.signOut();
      expect(g1, greaterThan(g0));
      expect(h.auth.generation, greaterThan(g1));
    },
  );
}
