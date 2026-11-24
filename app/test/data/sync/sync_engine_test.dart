import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The sync run: what it sends, how it pages and acknowledges, the cursor,
/// the account binding, the clock offset and the failures (T5, L16).
void main() {
  late FakeSyncServer server;
  late SyncDevice device;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();

  setUp(() {
    server = FakeSyncServer(clock: () => device.now);
    device = SyncDevice(server);
  });

  Future<String?> cursor() => device.setting(SyncKeys.cursor);

  Future<int> outboxSize() async =>
      (await device.db.select(device.db.syncOutbox).get()).length;

  List<Map<String, Object?>> listOf(
    Map<String, Object?> request,
    String kind,
  ) => [
    for (final item
        in (((request['changes'] as Map?) ?? const {})[kind] as List?) ??
            const [])
      item as Map<String, Object?>,
  ];

  group('the payload', () {
    test('is built from the current rows of every queued item', () async {
      await device.podcasts.subscribe(feed);
      await device.states.savePosition(feed, 'g1', const Duration(seconds: 5));
      device.now = device.now.add(const Duration(minutes: 1));
      await device.states.savePosition(feed, 'g1', const Duration(seconds: 20));
      device.now = device.now.add(const Duration(minutes: 1));
      await device.states.markPlayed(feed, 'g2');
      final podcast = (await device.podcasts.watchSubscriptions().first).single;
      await device.queue.addLast(podcast, podcast.episodes[1]);
      await device.queue.addLast(podcast, podcast.episodes[0]);
      await device.settings.setSpeed(1.5);
      await device.settings.setSkipBack(10);
      await device.settings.setAutoplayQueue(false);
      await device.settings.setContinueWithPodcast(false);
      await device.settings.setHeadsetButtons(HeadsetButtonsMode.episode);
      // Only the title of the row counts: a refresh renamed it, unqueued.
      await device.db.customStatement(
        "UPDATE podcasts SET title = 'Renamed' WHERE feed_url = '$feedKey'",
      );
      final id = await device.db.deviceId();

      await device.sync();

      final request = server.requests.first;
      expect(request['cursor'], isNull);
      expect(listOf(request, 'subscriptions'), [
        {
          'feed_url': feedKey,
          'title': 'Renamed',
          'added_at': ms(syncEpoch),
          'removed': false,
          'updated_at': ms(syncEpoch),
          'device_id': id,
        },
      ]);
      expect(listOf(request, 'episode_states'), [
        {
          'feed_url': feedKey,
          'guid': 'g1',
          'position_ms': 20000,
          'played': false,
          'archived': false,
          'updated_at': ms(syncEpoch.add(const Duration(minutes: 1))),
          'device_id': id,
        },
        {
          'feed_url': feedKey,
          'guid': 'g2',
          'position_ms': 0,
          'played': true,
          'played_at': ms(syncEpoch.add(const Duration(minutes: 2))),
          'archived': false,
          'updated_at': ms(syncEpoch.add(const Duration(minutes: 2))),
          'device_id': id,
        },
      ]);
      final queue = (request['changes'] as Map)['queue'] as Map;
      expect(queue['items'], [
        {'feed_url': feedKey, 'guid': 'g2'},
        {'feed_url': feedKey, 'guid': 'g1'},
      ]);
      // Stamps never repeat: a few ms after the clock reading.
      expect(
        queue['updated_at'] as int,
        inInclusiveRange(
          ms(syncEpoch.add(const Duration(minutes: 2))),
          ms(syncEpoch.add(const Duration(minutes: 2))) + 50,
        ),
      );
      expect(queue['device_id'], id);
      expect(
        {for (final s in listOf(request, 'settings')) s['key']: s['value']},
        {
          'playback_speed': 1.5,
          'skip_back_seconds': 10,
          'autoplay_queue': false,
          'continue_with_podcast': false,
          'headset_buttons': 'episode',
        },
      );
    });

    test('leaves out what was not queued', () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      await device.states.markPlayed(feed, 'g1');
      server.requests.clear();
      await device.sync();
      final request = server.requests.first;
      expect(listOf(request, 'subscriptions'), isEmpty);
      expect(listOf(request, 'settings'), isEmpty);
      expect((request['changes'] as Map?)?['queue'], isNull);
      expect(listOf(request, 'episode_states'), hasLength(1));
    });

    test('a tombstone is sent as removed', () async {
      await device.podcasts.subscribe(feed);
      await device.podcasts.unsubscribe(feed);
      await device.sync();
      final sub = listOf(server.requests.first, 'subscriptions').single;
      expect(sub['removed'], isTrue);
      expect(server.subscription('u1', feedKey)!['removed'], isTrue);
    });

    test('an item that cannot be sent is dropped, the rest goes', () async {
      final longGuid = 'g' * 1100;
      await device.states.markPlayed(feed, longGuid);
      await device.states.markPlayed(Uri.parse('ftp://a.example.com/f'), 'x');
      await device.states.markPlayed(feed, 'ok');
      await device.sync();
      final states = listOf(server.requests.first, 'episode_states');
      expect(states.map((s) => s['guid']), ['ok']);
      expect(await outboxSize(), 0);
    });

    test('more than the per-request limit goes in several requests', () async {
      for (var i = 0; i < 1200; i++) {
        await device.db
            .into(device.db.episodeStates)
            .insert(
              EpisodeStatesCompanion.insert(
                feedUrl: feedKey,
                guid: 'g$i',
                updatedAt: syncEpoch,
                deviceId: 'd',
              ),
            );
      }
      await device.db.batch((b) {
        for (var i = 0; i < 1200; i++) {
          b.customStatement(
            'INSERT INTO sync_outbox (kind, item_key, enqueued_at) '
            "VALUES ('episode_state', ?, ?)",
            ['$feedKey\ng$i', 1000 + i],
          );
        }
      });
      await device.sync();
      final counts = [
        for (final r in server.requests) listOf(r, 'episode_states').length,
      ];
      expect(counts.where((c) => c > 0), hasLength(greaterThan(1)));
      expect(counts.every((c) => c <= 1000), isTrue);
      expect(counts.fold<int>(0, (a, b) => a + b), 1200);
      expect(await outboxSize(), 0);
    });

    test(
      'the cursor of the first request is null, then the stored one',
      () async {
        await device.podcasts.subscribe(feed);
        await device.sync();
        expect(server.requests.first['cursor'], isNull);
        expect(await cursor(), isNotNull);
        final stored = await cursor();
        await device.states.markPlayed(feed, 'g1');
        await device.sync();
        expect(server.requests.last['cursor'], stored);
        expect(await cursor(), isNot(stored));
      },
    );
  });

  group('paging and acknowledging', () {
    test('keeps calling with the cursor until more is false', () async {
      server.pageSize = 2;
      for (var i = 1; i <= 5; i++) {
        server.seedEpisodeState(
          'u1',
          feedUrl: feedKey,
          guid: 'r$i',
          updatedAt: ms(syncEpoch) + i,
        );
      }
      await device.sync();
      expect([for (final r in server.requests) r['cursor']], [null, '2', '4']);
      expect(
        await device.db.select(device.db.episodeStates).get(),
        hasLength(5),
      );
      expect(await cursor(), '5');
    });

    test('clears the outbox only after the last page', () async {
      server.pageSize = 1;
      for (final g in ['g1', 'g2', 'g3']) {
        await device.states.markPlayed(feed, g);
      }
      final sizes = <int>[];
      server.onRequest = (_) async => sizes.add(await outboxSize());
      await device.sync();
      expect(server.requests, hasLength(3));
      expect(sizes, [3, 3, 3]);
      expect(await outboxSize(), 0);
    });

    test(
      'a failure between pages keeps the outbox and the applied cursor',
      () async {
        server.pageSize = 1;
        for (final g in ['g1', 'g2', 'g3']) {
          await device.states.markPlayed(feed, g);
        }
        server.onRequest = (r) async {
          if (r['cursor'] == '1') {
            server.failures.add(const SyncException(SyncFailureKind.network));
          }
        };
        await expectLater(
          device.engine.run(),
          throwsA(
            isA<SyncException>().having(
              (e) => e.kind,
              'kind',
              SyncFailureKind.network,
            ),
          ),
        );
        expect(await outboxSize(), 3);
        expect(await cursor(), '1');

        server.onRequest = null;
        server.requests.clear();
        await device.sync();
        expect(server.requests.first['cursor'], '1');
        expect(await outboxSize(), 0);
        expect(await cursor(), '3');
      },
    );

    test('a change made while the run is in flight stays queued', () async {
      await device.states.markPlayed(feed, 'g1');
      var fired = false;
      server.onRequest = (_) async {
        if (fired) return;
        fired = true;
        device.now = device.now.add(const Duration(seconds: 1));
        await device.states.markPlayed(feed, 'g1');
        await device.states.markPlayed(feed, 'g2');
      };
      await device.sync();
      expect(await device.outbox(), {
        (SyncKind.episodeState, '$feedKey\ng1'),
        (SyncKind.episodeState, '$feedKey\ng2'),
      });

      server.onRequest = null;
      await device.sync();
      expect(await outboxSize(), 0);
      expect(server.episodeState('u1', feedKey, 'g2'), isNotNull);
      expect(
        server.episodeState('u1', feedKey, 'g1')!['updated_at'],
        ms(syncEpoch.add(const Duration(seconds: 1))),
      );
    });

    test('rows that were queued before the run and sent are removed', () async {
      await device.podcasts.subscribe(feed);
      await device.states.markPlayed(feed, 'g1');
      await device.sync();
      expect(await outboxSize(), 0);
    });

    test('an empty outbox still pulls', () async {
      server.seedEpisodeState('u1', feedUrl: feedKey, guid: 'r1', updatedAt: 5);
      await device.sync();
      expect(server.requests, hasLength(1));
      expect(
        await device.db.select(device.db.episodeStates).get(),
        hasLength(1),
      );
    });
  });

  group('invalid_cursor', () {
    test('resets the cursor and runs again once', () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      await device.db
          .into(device.db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion(
              key: const Value(SyncKeys.cursor),
              value: const Value('999'),
            ),
          );
      server.requests.clear();
      await device.states.markPlayed(feed, 'g1');
      await device.sync();
      expect([for (final r in server.requests) r['cursor']], ['999', null]);
      expect(server.episodeState('u1', feedKey, 'g1'), isNotNull);
      expect(await outboxSize(), 0);
      expect(await cursor(), isNot('999'));
    });

    test('a second invalid_cursor fails the run', () async {
      server.failures.addAll(const [
        SyncException(SyncFailureKind.invalidCursor),
        SyncException(SyncFailureKind.invalidCursor),
      ]);
      await expectLater(
        device.engine.run(),
        throwsA(
          isA<SyncException>().having(
            (e) => e.kind,
            'kind',
            SyncFailureKind.invalidCursor,
          ),
        ),
      );
      expect(server.requests, hasLength(2));
    });
  });

  group('the account', () {
    test(
      'the first sync of an account sends everything, queued or not',
      () async {
        await device.podcasts.subscribe(feed);
        await device.states.markPlayed(feed, 'g1');
        final podcast =
            (await device.podcasts.watchSubscriptions().first).single;
        await device.queue.addLast(podcast, podcast.episodes.first);
        await device.settings.setSpeed(1.25);
        // A value written before settings had stamps.
        await device.db
            .into(device.db.settings)
            .insertOnConflictUpdate(
              SettingsCompanion(
                key: const Value('skip_forward_seconds'),
                value: const Value('45'),
              ),
            );
        await device.db.delete(device.db.syncOutbox).go();

        await device.sync();

        final request = server.requests.first;
        expect(request['cursor'], isNull);
        expect(listOf(request, 'subscriptions'), hasLength(1));
        expect(listOf(request, 'episode_states'), hasLength(1));
        expect((request['changes'] as Map)['queue'], isNotNull);
        final settings = {
          for (final s in listOf(request, 'settings')) s['key']: s,
        };
        expect(settings.keys, {'playback_speed', 'skip_forward_seconds'});
        expect(settings['skip_forward_seconds']!['value'], 45);
        expect(settings['skip_forward_seconds']!['updated_at'], 0);
        expect(await device.setting(SyncKeys.accountId), 'u1');
      },
    );

    test('another account resets the cursor and sends a snapshot', () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      expect(await cursor(), isNotNull);
      await device.states.markPlayed(feed, 'g1');
      await device.sync();
      server.requests.clear();

      device.userId = 'u2';
      await device.sync();

      final request = server.requests.first;
      expect(request['cursor'], isNull);
      expect(listOf(request, 'subscriptions'), hasLength(1));
      expect(listOf(request, 'episode_states'), hasLength(1));
      expect(server.subscription('u2', feedKey), isNotNull);
      expect(server.subscription('u1', feedKey), isNotNull);
      expect(await device.setting(SyncKeys.accountId), 'u2');
    });

    test('the same account keeps the cursor and sends no snapshot', () async {
      await device.podcasts.subscribe(feed);
      await device.sync();
      server.requests.clear();
      await device.sync();
      final request = server.requests.single;
      expect(request['cursor'], isNotNull);
      expect(listOf(request, 'subscriptions'), isEmpty);
    });

    test('the first sync merges both ways', () async {
      server.seedSubscription(
        'u1',
        feedUrl: 'https://b.example.com/feed',
        title: 'Bravo',
        updatedAt: ms(syncEpoch),
      );
      await device.podcasts.subscribe(feed);
      await device.sync();
      expect(server.subscription('u1', feedKey), isNotNull);
      final rows = await device.db.select(device.db.podcasts).get();
      expect(rows.map((r) => r.feedUrl).toSet(), {
        feedKey,
        'https://b.example.com/feed',
      });
    });

    test('reset forgets the sync state and keeps the library', () async {
      await device.podcasts.subscribe(feed);
      await device.states.markPlayed(feed, 'g1');
      await device.sync();
      await device.states.markPlayed(feed, 'g2');
      await device.engine.reset();
      expect(await cursor(), isNull);
      expect(await device.setting(SyncKeys.accountId), isNull);
      expect(await device.setting(SyncKeys.lastSyncedAt), isNull);
      expect(await outboxSize(), 0);
      expect(await device.engine.lastSyncedAt(), isNull);
      expect(await device.db.select(device.db.podcasts).get(), hasLength(1));
      expect(
        await device.db.select(device.db.episodeStates).get(),
        hasLength(2),
      );
    });

    test('not signed in sends nothing', () async {
      final engine = SyncEngine(
        db: device.db,
        transport: server,
        credentials: () =>
            throw const AccountException(AccountFailureKind.notSignedIn),
        commit: <T>(generation, body) => body(),
        clock: () => device.now,
      );
      await device.states.markPlayed(feed, 'g1');
      await expectLater(
        engine.run(),
        throwsA(
          isA<SyncException>().having(
            (e) => e.kind,
            'kind',
            SyncFailureKind.notSignedIn,
          ),
        ),
      );
      expect(server.requests, isEmpty);
      expect(await outboxSize(), 1);
    });

    test('a session that changed meanwhile is not a sign-out', () async {
      final engine = SyncEngine(
        db: device.db,
        transport: server,
        credentials: () =>
            throw const AccountException(AccountFailureKind.sessionChanged),
        commit: <T>(generation, body) => body(),
        clock: () => device.now,
      );
      await expectLater(
        engine.run(),
        throwsA(
          isA<SyncException>()
              .having((e) => e.kind, 'kind', SyncFailureKind.sessionChanged)
              .having((e) => e.retryable, 'retryable', isTrue),
        ),
      );
      expect(server.requests, isEmpty);
    });

    test(
      'a failing refresh of the token is a network failure, not sign-out',
      () async {
        final engine = SyncEngine(
          db: device.db,
          transport: server,
          credentials: () =>
              throw const AccountException(AccountFailureKind.network),
          commit: <T>(generation, body) => body(),
          clock: () => device.now,
        );
        await expectLater(
          engine.run(),
          throwsA(
            isA<SyncException>().having(
              (e) => e.kind,
              'kind',
              SyncFailureKind.network,
            ),
          ),
        );
      },
    );
  });

  group('the clock offset', () {
    int offsetOf(int serverDelta) =>
        ms(syncEpoch) + 100 + serverDelta; // server clock at the midpoint

    test('is the server time minus the midpoint of send and receive', () async {
      server.duringRequest = () =>
          device.now = device.now.add(const Duration(milliseconds: 200));
      server.serverTimeOverride = () => offsetOf(3000);
      await device.sync();
      expect(await device.setting(SyncKeys.clockOffsetMs), '3000');
      expect(await device.db.clockOffsetMs(), 3000);
    });

    test('is the median of the last five measurements', () async {
      server.duringRequest = () =>
          device.now = device.now.add(const Duration(milliseconds: 200));
      var round = 0;
      final deltas = [1000, 2000, 3000, 4000, 5000, 100000];
      server.serverTimeOverride = () => ms(device.now) - 100 + deltas[round];
      for (; round < deltas.length; round++) {
        await device.sync();
      }
      expect(await device.setting(SyncKeys.clockOffsetMs), '4000');
    });

    test('stamps the next local write with the corrected clock', () async {
      server.duringRequest = () =>
          device.now = device.now.add(const Duration(milliseconds: 200));
      server.serverTimeOverride = () => ms(device.now) - 100 + 3000;
      await device.sync();
      await device.states.markPlayed(feed, 'g1');
      final row = await device.db.select(device.db.episodeStates).getSingle();
      expect(row.updatedAt.toUtc(), device.now.add(const Duration(seconds: 3)));
    });

    test(
      'a clock far in the future still sends its stamps, corrected',
      () async {
        // The device clock runs one day ahead of the server.
        final ahead = SyncDevice(
          server,
          start: syncEpoch.add(const Duration(days: 1)),
        );
        server.serverTimeOverride = () => ms(syncEpoch);
        await ahead.sync();
        expect(await ahead.db.clockOffsetMs(), -86400000);
        await ahead.states.markPlayed(feed, 'g1');
        final row = await ahead.db.select(ahead.db.episodeStates).getSingle();
        expect(row.updatedAt.toUtc(), syncEpoch);
      },
    );

    test('a failed run records no measurement', () async {
      server.failures.add(const SyncException(SyncFailureKind.network));
      await expectLater(device.engine.run(), throwsA(isA<SyncException>()));
      expect(await device.setting(SyncKeys.clockOffsetMs), isNull);
    });
  });

  group('failures', () {
    for (final kind in [
      SyncFailureKind.network,
      SyncFailureKind.server,
      SyncFailureKind.unauthorized,
      SyncFailureKind.invalidRequest,
      SyncFailureKind.unavailable,
    ]) {
      test('${kind.name} keeps the outbox and the cursor', () async {
        await device.podcasts.subscribe(feed);
        await device.sync();
        await device.states.markPlayed(feed, 'g1');
        final before = await cursor();
        server.failures.add(SyncException(kind));
        await expectLater(
          device.engine.run(),
          throwsA(isA<SyncException>().having((e) => e.kind, 'kind', kind)),
        );
        expect(await outboxSize(), 1);
        expect(await cursor(), before);
        expect(await device.engine.lastSyncedAt(), isNotNull);
      });
    }

    test('retryable kinds', () {
      expect(const SyncException(SyncFailureKind.network).retryable, isTrue);
      expect(const SyncException(SyncFailureKind.server).retryable, isTrue);
      expect(
        const SyncException(SyncFailureKind.unauthorized).retryable,
        isFalse,
      );
      expect(
        const SyncException(SyncFailureKind.notSignedIn).retryable,
        isFalse,
      );
    });

    test('concurrent runs share one', () async {
      await device.states.markPlayed(feed, 'g1');
      final a = device.engine.run();
      final b = device.engine.run();
      await Future.wait([a, b]);
      expect(server.requests, hasLength(1));
    });

    test('a later run works after a failed one', () async {
      server.failures.add(const SyncException(SyncFailureKind.network));
      await expectLater(device.engine.run(), throwsA(isA<SyncException>()));
      await device.engine.run();
    });
  });

  group('last synced', () {
    test('is stored on success with the device clock', () async {
      expect(await device.engine.lastSyncedAt(), isNull);
      device.now = device.now.add(const Duration(minutes: 7));
      await device.sync();
      expect(await device.engine.lastSyncedAt(), device.now);
    });
  });

  group('pending changes', () {
    test('emits for changes queued before and after listening', () async {
      await device.states.markPlayed(feed, 'g1');
      var events = 0;
      final sub = device.engine.pendingChanges.listen((_) => events++);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(events, 1);
      await device.states.markPlayed(feed, 'g2');
      await pumpEventQueue();
      expect(events, 2);
    });

    test('does not emit when the engine clears the outbox', () async {
      await device.sync(); // binds the account: no snapshot afterwards
      await device.states.markPlayed(feed, 'g1');
      var events = 0;
      final sub = device.engine.pendingChanges.listen((_) => events++);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await device.sync();
      await pumpEventQueue();
      expect(events, 1);
    });

    test('a remote apply does not emit', () async {
      var events = 0;
      final sub = device.engine.pendingChanges.listen((_) => events++);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      server.seedEpisodeState('u1', feedUrl: feedKey, guid: 'r', updatedAt: 9);
      await device.sync();
      await pumpEventQueue();
      expect(events, 0);
    });
  });
}
