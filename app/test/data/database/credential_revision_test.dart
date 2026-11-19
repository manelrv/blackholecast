import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/credentials/secure_credential_store.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/credential_store.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import 'drift_podcast_repository_refresh_test.dart' show feedXml;

/// Keychain operations racing a replacement subscription written by another
/// repository instance (another isolate in production), and the Android
/// keychain options.
class _Gate {
  final entered = Completer<void>();
  final release = Completer<void>();

  Future<void> wait() {
    entered.complete();
    return release.future;
  }
}

class _Store extends FakeCredentialStore {
  _Gate? readPause;
  _Gate? writePause;
  _Gate? deletePause;

  @override
  Future<FeedCredentials?> read(Uri feedUrl) async {
    final gate = readPause;
    readPause = null;
    await gate?.wait();
    return super.read(feedUrl);
  }

  @override
  Future<void> write(Uri feedUrl, FeedCredentials credentials) async {
    final gate = writePause;
    writePause = null;
    await gate?.wait();
    await super.write(feedUrl, credentials);
  }

  @override
  Future<void> delete(Uri feedUrl) async {
    final gate = deletePause;
    deletePause = null;
    await gate?.wait();
    await super.delete(feedUrl);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final feed = Uri.parse('https://example.com/feed');
  const oldLogin = FeedCredentials(username: 'old', password: 'pw');
  const newLogin = FeedCredentials(username: 'new', password: 'pw');

  group('keychain operations across repository instances', () {
    late AppDatabase db;
    late _Store store;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      store = _Store();
      addTearDown(db.close);
    });

    http.Response ok(String title) => http.Response(
      feedXml(title, ['episode']),
      200,
      headers: {'content-type': 'application/rss+xml'},
    );

    DriftPodcastRepository repo(
      FutureOr<http.Response> Function(http.Request) respond,
    ) => DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async => respond(request)),
        userAgent: 'test',
      ),
      credentialStore: store,
    );

    test(
      'a delayed failed delete does not disable the replacement login',
      () async {
        final first = repo((_) => ok('First'));
        final requests = <http.Request>[];
        final second = repo((request) {
          requests.add(request);
          return ok('Replacement');
        });
        await first.subscribe(feed, credentials: oldLogin);
        final gate = store.deletePause = _Gate();
        store.failDeletes = true;
        final pending = first.subscribe(feed);
        await gate.entered.future;
        store.failDeletes = false;
        await second.subscribe(feed, credentials: newLogin);
        store.failDeletes = true;
        gate.release.complete();
        await pending;
        store.failDeletes = false;

        requests.clear();
        await second.refresh(feed);
        expect(
          requests.single.headers['authorization'],
          'Basic ${base64Encode(utf8.encode('new:pw'))}',
        );
      },
    );

    test(
      'a superseded sign-in does not enable its login on a plain replacement',
      () async {
        var explicitRequests = 0;
        final first = repo((request) {
          if (request.headers['authorization'] != null &&
              ++explicitRequests == 2) {
            return http.Response('', 503);
          }
          return ok('First');
        });
        final requests = <http.Request>[];
        final second = repo((request) {
          requests.add(request);
          return ok('Plain replacement');
        });
        await first.subscribe(feed);
        final gate = store.writePause = _Gate();
        final pending = expectLater(
          first.refresh(feed, credentials: newLogin),
          throwsA(isA<FeedFetchException>()),
        );
        await gate.entered.future;
        await second.subscribe(feed);
        gate.release.complete();
        await pending;

        expect(explicitRequests, 2);
        requests.clear();
        await second.refresh(feed);
        expect(requests.single.headers['authorization'], isNull);
      },
    );

    test(
      'a stale unreadable login cannot mark the replacement unauthorized',
      () async {
        final first = repo((_) => ok('Private'));
        final second = repo((_) => ok('Public replacement'));
        await first.subscribe(feed, credentials: oldLogin);
        final gate = store.readPause = _Gate();
        store.failReads = true;
        final pending = first
            .refresh(feed)
            .then<void>(
              (_) {},
              onError: (Object error) {
                expect(error, isA<FeedFetchException>());
              },
            );
        await gate.entered.future;
        store.failReads = false;
        await second.subscribe(feed);
        store.failReads = true;
        final before = await db.select(db.podcasts).getSingle();
        gate.release.complete();
        await pending;
        store.failReads = false;

        expect(await second.watchRefreshProblem(feed).first, isNull);
        expect(
          (await db.select(db.podcasts).getSingle()).revision,
          before.revision,
        );
      },
    );
  });

  test(
    'an Android decrypt failure is not reset into an absent login',
    () async {
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final previous = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = previous;
        messenger.setMockMethodCallHandler(channel, null);
      });

      Object? resetOnError;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'read');
        resetOnError = (call.arguments as Map)['options']['resetOnError'];
        if (resetOnError == 'true') return null;
        throw PlatformException(code: 'decrypt_failed');
      });

      await expectLater(
        const SecureCredentialStore().read(feed),
        throwsA(isA<CredentialStoreUnavailable>()),
      );
      expect(resetOnError, 'false');
    },
  );
}
