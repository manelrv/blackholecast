import 'dart:convert';

import 'package:blackholecast/app/sync_automation.dart';
import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/data/account/auth_session.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/account_token_store.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_account_repository.dart';
import '../support/fake_account_token_store.dart';
import '../support/fake_cover_cache_manager.dart';
import '../support/fake_auto_downloader.dart';
import '../support/fake_credential_store.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_refresh_stamp_store.dart';
import '../support/fake_sync_controller.dart';

/// How the sync pieces are wired: the controller and engine providers, the
/// refresh hook and the lifecycle widget (T5).
void main() {
  // Tests run without --dart-define=BLACKHOLECAST_API_URL: a build without a
  // server.
  test('a build without a server never opens the database for sync', () async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith(
          (ref) => throw StateError('the database must not be opened'),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(syncEngineProvider), isNull);
    final controller = container.read(syncControllerProvider);
    expect(controller.status, const SyncStatus());
    await pumpEventQueue();
    controller.requestSync();
    await controller.syncNow();
    expect(container.read(syncControllerProvider), same(controller));
  });

  test('the status provider starts with the current status', () async {
    final fake = FakeSyncController(const SyncStatus(syncing: true));
    final container = ProviderContainer(
      overrides: [syncControllerProvider.overrideWithValue(fake)],
    );
    addTearDown(container.dispose);
    final seen = <SyncStatus>[];
    container.listen(syncStatusProvider, (_, next) {
      if (next.value != null) seen.add(next.value!);
    }, fireImmediately: true);
    await pumpEventQueue();
    fake.emit(const SyncStatus());
    await pumpEventQueue();
    expect(seen, [const SyncStatus(syncing: true), const SyncStatus()]);
  });

  group('with an account', () {
    late AppDatabase db;
    late FakeAccountTokenStore tokens;
    late List<http.Request> requests;
    late http.Response Function(http.Request) answer;
    late FakeDownloadManager downloads;
    late FakeCredentialStore credentials;
    late FakeAccountRepository account;
    late FakePodcastRepository repository;

    final feed = Uri.parse('https://a.example.com/feed');

    String syncAnswer({List<Object?> subscriptions = const []}) => jsonEncode({
      'cursor': '1',
      'server_time': DateTime.now().millisecondsSinceEpoch,
      'more': false,
      'changes': {
        'subscriptions': subscriptions,
        'episode_states': <Object?>[],
        'queue': null,
        'settings': <Object?>[],
      },
    });

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      tokens = FakeAccountTokenStore();
      requests = [];
      downloads = FakeDownloadManager();
      credentials = FakeCredentialStore();
      repository = FakePodcastRepository();
      account = FakeAccountRepository(const SignedIn(email: 'ana@example.com'));
      answer = (_) => http.Response(
        syncAnswer(),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    ProviderContainer container() {
      final api = AccountApi(
        baseUrl: Uri.parse('https://sync.example.com'),
        client: MockClient((request) async {
          requests.add(request);
          return answer(request);
        }),
        userAgent: 'test',
        appToken: 'fake-app-token',
      );
      tokens.session = StoredSession(
        accessToken: 'access-1',
        accessExpiresAt: DateTime.now().add(const Duration(hours: 1)),
        refreshToken: 'refresh-1',
        userId: 'u1',
        email: 'ana@example.com',
        origin: api.origin,
      );
      final c = ProviderContainer(
        overrides: [
          accountsAvailableProvider.overrideWithValue(true),
          accountApiProvider.overrideWithValue(api),
          authSessionProvider.overrideWithValue(
            AuthSession(api: api, store: tokens),
          ),
          accountRepositoryProvider.overrideWithValue(account),
          databaseProvider.overrideWithValue(db),
          downloadManagerProvider.overrideWithValue(downloads),
          credentialStoreProvider.overrideWithValue(credentials),
          podcastRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('signed in: the controller syncs at once with the session', () async {
      final c = container();
      await DriftEpisodeStateRepository(db).markPlayed(feed, 'g1');
      c.read(syncControllerProvider);
      await pumpEventQueue();
      final sync = requests.singleWhere((r) => r.url.path == '/v1/sync');
      expect(sync.headers['Authorization'], 'Bearer access-1');
      expect(c.read(syncControllerProvider).status.lastSyncedAt, isNotNull);
    });

    test(
      'a remote unsubscribe asks the podcast repository to clean up',
      () async {
        await db
            .into(db.podcasts)
            .insert(
              PodcastsCompanion.insert(
                feedUrl: feed.toString(),
                title: 'Alpha',
                type: 'episodic',
                addedAt: DateTime.utc(2026, 1, 1),
                updatedAt: DateTime.utc(2026, 1, 1),
                deviceId: 'd',
                removed: const Value(false),
              ),
            );
        answer = (_) => http.Response(
          syncAnswer(
            subscriptions: [
              {
                'feed_url': feed.toString(),
                'title': 'Alpha',
                'added_at': 1,
                'removed': true,
                'updated_at': DateTime.now().millisecondsSinceEpoch + 60000,
                'device_id': 'other',
              },
            ],
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
        final c = container();
        c.read(syncControllerProvider);
        await pumpEventQueue();
        expect(repository.remoteCleanups, [(feed, 1)]);
      },
    );

    test('sign-out resets the sync state', () async {
      final c = container();
      await DriftEpisodeStateRepository(db).markPlayed(feed, 'g1');
      c.read(syncControllerProvider);
      await pumpEventQueue();
      account.emit(const SignedOut());
      await pumpEventQueue();
      expect(await db.select(db.syncOutbox).get(), isEmpty);
      final keys = {for (final s in await db.select(db.settings).get()) s.key};
      expect(keys, isNot(contains('sync_account_id')));
    });

    test(
      'a foreground refresh asks for a sync and starts the downloads',
      () async {
        final fake = FakeSyncController();
        final auto = FakeAutoDownloader();
        final repository = FakePodcastRepository();
        final c = ProviderContainer(
          overrides: [
            refreshStampStoreProvider.overrideWithValue(
              FakeRefreshStampStore(),
            ),
            syncControllerProvider.overrideWithValue(fake),
            autoDownloaderProvider.overrideWithValue(auto),
            podcastRepositoryProvider.overrideWithValue(repository),
            coverCacheManagerProvider.overrideWithValue(
              FakeCoverCacheManager(),
            ),
          ],
        );
        addTearDown(c.dispose);
        await c.read(feedRefreshControllerProvider).refreshAll();
        await pumpEventQueue();
        expect(fake.requests, 1);
        expect(auto.runCalls, 1);
      },
    );

    test('a failed refresh asks for nothing', () async {
      final fake = FakeSyncController();
      final repository = FakePodcastRepository()
        ..refreshAllError = StateError('x');
      final c = ProviderContainer(
        overrides: [
          refreshStampStoreProvider.overrideWithValue(FakeRefreshStampStore()),
          syncControllerProvider.overrideWithValue(fake),
          autoDownloaderProvider.overrideWithValue(FakeAutoDownloader()),
          podcastRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(c.dispose);
      await c
          .read(feedRefreshControllerProvider)
          .refreshAll()
          .then((_) {}, onError: (Object _) {});
      await pumpEventQueue();
      expect(fake.requests, 0);
    });
  });

  group('SyncAutomation', () {
    testWidgets('syncs when the app comes back to the foreground', (
      tester,
    ) async {
      final fake = FakeSyncController();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [syncControllerProvider.overrideWithValue(fake)],
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: SyncAutomation(child: SizedBox()),
          ),
        ),
      );
      expect(fake.requests, 0, reason: 'the controller itself syncs at start');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(fake.requests, 0);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(fake.requests, 1);
    });
  });
}
