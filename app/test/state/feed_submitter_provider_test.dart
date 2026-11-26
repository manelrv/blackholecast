import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../data/account/account_test_support.dart';
import '../support/fake_credential_store.dart';

import 'package:blackholecast/domain/feed_credentials.dart';

void main() {
  final feed = Uri.parse('https://a.example/f.xml');

  ProviderContainer containerFor(Harness? h, FakeCredentialStore creds) {
    final container = ProviderContainer(
      overrides: [
        accountApiProvider.overrideWithValue(h?.api),
        authSessionProvider.overrideWithValue(h?.auth),
        credentialStoreProvider.overrideWithValue(creds),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('signed in: one POST with the session token', () async {
    final requests = <http.Request>[];
    final h = Harness(
      MockClient((r) async {
        requests.add(r);
        return jsonResponse(200, {'status': 'submitted'});
      }),
      session: storedSession(),
    );
    final c = containerFor(h, FakeCredentialStore());
    final submitter = c.read(feedSubmitterProvider);
    await submitter.submit(feed);
    await submitter.submit(feed);
    expect(requests, hasLength(1));
    expect(requests.single.headers['Authorization'], 'Bearer access-1');
  });

  test('signed out or without a server: no request', () async {
    final requests = <http.Request>[];
    final h = Harness(
      MockClient((r) async {
        requests.add(r);
        return jsonResponse(200, {'status': 'submitted'});
      }),
    );
    expect(
      await containerFor(
        h,
        FakeCredentialStore(),
      ).read(feedSubmitterProvider).submit(feed),
      isNull,
    );
    expect(
      await containerFor(
        null,
        FakeCredentialStore(),
      ).read(feedSubmitterProvider).submit(feed),
      isNull,
    );
    expect(requests, isEmpty);
  });

  test('stored credentials, or an unreadable keychain: no request', () async {
    final requests = <http.Request>[];
    final h = Harness(
      MockClient((r) async {
        requests.add(r);
        return jsonResponse(200, {'status': 'submitted'});
      }),
      session: storedSession(),
    );
    final stored = FakeCredentialStore()
      ..seed(feed, const FeedCredentials(username: 'u', password: 'p'));
    expect(
      await containerFor(h, stored).read(feedSubmitterProvider).submit(feed),
      isNull,
    );
    final locked = FakeCredentialStore()..failReads = true;
    expect(
      await containerFor(h, locked).read(feedSubmitterProvider).submit(feed),
      isNull,
    );
    expect(requests, isEmpty);
  });

  test('a 503 is silent', () async {
    final h = Harness(
      MockClient((_) async => errorResponse(503, 'submission_unavailable')),
      session: storedSession(),
    );
    final c = containerFor(h, FakeCredentialStore());
    expect(await c.read(feedSubmitterProvider).submit(feed), isNull);
  });
}
