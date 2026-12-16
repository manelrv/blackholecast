import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:drift/drift.dart'
    show BooleanExpressionOperators, OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// Applying remote changes: the last-writer-wins rule `(updated_at,
/// device_id)` per kind, and that an apply never queues anything (T5, L16).
void main() {
  late FakeSyncServer server;
  late SyncDevice device;
  late String id;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  const other = 'https://remote.example.com/feed';
  final t0 = ms(syncEpoch);

  setUp(() async {
    server = FakeSyncServer(clock: () => device.now);
    device = SyncDevice(server);
    id = await device.db.deviceId();
    // Bound to the account already: no snapshot of local rows in these tests.
    await device.sync();
    server.requests.clear();
  });

  Future<PodcastRow?> podcast(String url) => (device.db.select(
    device.db.podcasts,
  )..where((p) => p.feedUrl.equals(url))).getSingleOrNull();

  Future<EpisodeStateRow?> state(String guid, [String? url]) =>
      (device.db.select(device.db.episodeStates)..where(
            (s) => s.feedUrl.equals(url ?? feedKey) & s.guid.equals(guid),
          ))
          .getSingleOrNull();

  Future<List<(String, String)>> queueRows() async => [
    for (final r in await (device.db.select(
      device.db.queueItems,
    )..orderBy([(q) => OrderingTerm.asc(q.position)])).get())
      (r.feedUrl, r.guid),
  ];

  String smaller(String deviceId) => deviceId.substring(0, deviceId.length - 1);
  String larger(String deviceId) => '${deviceId}z';

  group('subscriptions', () {
    test('a newer remote subscription is stored without fetching', () async {
      server.seedSubscription(
        'u1',
        feedUrl: other,
        title: 'Remote title',
        addedAt: t0 - 5000,
        updatedAt: t0 + 10,
        deviceId: 'dev-x',
      );
      await device.engine.run();
      final row = (await podcast(other))!;
      expect(row.title, 'Remote title');
      expect(row.removed, isFalse);
      expect(
        row.addedAt.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(t0 - 5000, isUtc: true),
      );
      expect(
        row.updatedAt.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(t0 + 10, isUtc: true),
      );
      expect(row.deviceId, 'dev-x');
      expect(row.lastRefreshedAt, isNull);
      expect(await device.db.select(device.db.episodes).get(), isEmpty);
      expect(await device.outbox(), isEmpty);
    });

    test('a new active subscription is fetched in the background', () async {
      server.seedSubscription('u1', feedUrl: other, updatedAt: t0 + 10);
      await device.sync();
      expect(device.refreshed, [Uri.parse(other)]);
      expect(await device.db.select(device.db.episodes).get(), hasLength(2));
      expect(await device.outbox(), isEmpty, reason: 'a fetch is not a change');
    });

    test('a failing fetch does not fail the sync', () async {
      server.seedSubscription('u1', feedUrl: other, updatedAt: t0 + 10);
      final engine = SyncEngine(
        db: device.db,
        transport: server,
        credentials: () async => (
          accessToken: FakeSyncServer.tokenFor('u1'),
          userId: 'u1',
          generation: 1,
        ),
        commit: <T>(generation, body) => body(),
        clock: () => device.now,
        refreshFeed: (_) async => throw StateError('host down'),
      );
      await engine.run();
      await engine.refreshesDone;
      expect(await podcast(other), isNotNull);
      expect(await engine.lastSyncedAt(), isNotNull);
    });

    test('an older remote subscription changes nothing', () async {
      await device.podcasts.subscribe(feed);
      await device.engine.run();
      server.seedSubscription(
        'u1',
        feedUrl: feedKey,
        title: 'Old',
        removed: true,
        updatedAt: t0 - 1000,
      );
      await device.sync();
      final row = (await podcast(feedKey))!;
      expect(row.removed, isFalse);
      expect(row.title, isNot('Old'));
    });

    test('the same pair (our own echo) changes nothing', () async {
      await device.podcasts.subscribe(feed);
      final revision = (await podcast(feedKey))!.revision;
      await device.sync();
      expect((await podcast(feedKey))!.revision, revision);
      expect(device.refreshed, isEmpty);
    });

    test('a tie on updated_at goes to the greater device id', () async {
      await device.podcasts.subscribe(feed);
      await device.engine.run();
      server.seedSubscription(
        'u1',
        feedUrl: feedKey,
        title: 'Lower id',
        updatedAt: t0,
        deviceId: smaller(id),
      );
      await device.sync();
      expect((await podcast(feedKey))!.title, isNot('Lower id'));

      server.seedSubscription(
        'u1',
        feedUrl: feedKey,
        title: 'Higher id',
        updatedAt: t0,
        deviceId: larger(id),
      );
      await device.sync();
      expect((await podcast(feedKey))!.title, 'Higher id');
      expect((await podcast(feedKey))!.deviceId, larger(id));
    });

    test(
      'a remote title change updates an active subscription, no fetch',
      () async {
        await device.podcasts.subscribe(feed);
        await device.engine.run();
        server.seedSubscription(
          'u1',
          feedUrl: feedKey,
          title: 'Renamed',
          updatedAt: t0 + 1,
        );
        await device.sync();
        expect((await podcast(feedKey))!.title, 'Renamed');
        expect(device.refreshed, isEmpty);
      },
    );

    test('a remote title with raw HTML entities is stored decoded (I33), for '
        'a new subscription and for an existing one', () async {
      server.seedSubscription(
        'u1',
        feedUrl: other,
        title: 'Horizonte &#8211; Iker',
        updatedAt: t0 + 10,
        deviceId: 'dev-x',
      );
      await device.engine.run();
      expect((await podcast(other))!.title, 'Horizonte \u2013 Iker');
      server.seedSubscription(
        'u1',
        feedUrl: other,
        title: 'Tom &amp; Jerry',
        updatedAt: t0 + 20,
        deviceId: 'dev-x',
      );
      await device.engine.run();
      expect((await podcast(other))!.title, 'Tom & Jerry');
      expect(await device.outbox(), isEmpty);
    });

    test('a remote resubscribe over a tombstone fetches it again', () async {
      await device.podcasts.subscribe(feed);
      await device.podcasts.unsubscribe(feed);
      await device.engine.run();
      server.seedSubscription('u1', feedUrl: feedKey, updatedAt: t0 + 5000);
      await device.sync();
      expect((await podcast(feedKey))!.removed, isFalse);
      expect(device.refreshed, [feed]);
    });

    test(
      'a remote tombstone removes the subscription like unsubscribe',
      () async {
        await device.podcasts.subscribe(feed);
        final p = (await device.podcasts.watchSubscriptions().first).single;
        await device.queue.addLast(p, p.episodes[0]);
        await device.queue.addLast(p, p.episodes[1]);
        await device.podcasts.subscribe(Uri.parse(other));
        final r = (await device.podcasts.watchSubscriptions().first).firstWhere(
          (x) => x.feedUrl.toString() == other,
        );
        await device.queue.addLast(r, r.episodes[0]);
        await device.engine.run();
        final stamp = await device.db.select(device.db.queueMeta).getSingle();
        server.requests.clear();

        server.seedSubscription(
          'u1',
          feedUrl: feedKey,
          removed: true,
          updatedAt: t0 + 60000,
          deviceId: 'dev-x',
        );
        await device.sync();

        final row = (await podcast(feedKey))!;
        expect(row.removed, isTrue);
        expect(row.deviceId, 'dev-x');
        expect(row.usesCredentials, isFalse);
        expect(await device.podcasts.watchSubscriptions().first, hasLength(1));
        expect(await device.db.select(device.db.episodes).get(), isNotEmpty);
        expect(await queueRows(), [(other, 'g1')]);
        expect(
          (await device.db.select(device.db.queueItems).getSingle()).position,
          0,
        );
        expect(device.unsubscribed, [feed]);
        // The queue change is a consequence, not a local edit: no new stamp.
        final after = await device.db.select(device.db.queueMeta).getSingle();
        expect(after.updatedAt, stamp.updatedAt);
        expect(await device.outbox(), isEmpty);
      },
    );

    test(
      'a remote tombstone for an unknown feed is kept as a tombstone',
      () async {
        server.seedSubscription(
          'u1',
          feedUrl: other,
          removed: true,
          updatedAt: t0 + 1,
        );
        await device.sync();
        expect((await podcast(other))!.removed, isTrue);
        expect(await device.podcasts.watchSubscriptions().first, isEmpty);
        expect(device.unsubscribed, isEmpty);
        expect(device.refreshed, isEmpty);
        // It keeps an older active item from resurrecting the feed.
        server.seedSubscription('u1', feedUrl: other, updatedAt: t0);
        await device.sync();
        expect((await podcast(other))!.removed, isTrue);
      },
    );

    test('feed URLs are normalized', () async {
      server.seedSubscription(
        'u1',
        feedUrl: 'HTTPS://Remote.Example.com:443/feed',
        updatedAt: t0 + 1,
      );
      await device.sync();
      expect(await podcast(other), isNotNull);
    });
  });

  group('episode states', () {
    test('a newer remote state replaces the local one', () async {
      await device.states.savePosition(feed, 'g1', const Duration(seconds: 5));
      await device.engine.run();
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        positionMs: 0,
        played: true,
        playedAt: t0 + 4000,
        updatedAt: t0 + 5000,
        deviceId: 'dev-x',
      );
      await device.sync();
      final row = (await state('g1'))!;
      expect(row.played, isTrue);
      expect(row.positionMs, 0);
      expect(
        row.playedAt!.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(t0 + 4000, isUtc: true),
      );
      expect(
        row.updatedAt.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(t0 + 5000, isUtc: true),
      );
      expect(row.deviceId, 'dev-x');
      expect(await device.outbox(), isEmpty);
    });

    test('a remote archive item is applied, and queues nothing', () async {
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        positionMs: 5000,
        updatedAt: t0 + 5000,
      );
      server.seedEpisodeArchive(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        updatedAt: t0 + 6000,
      );
      await device.sync();
      expect((await device.states.get(feed, 'g1')).archived, isTrue);
      expect((await state('g1'))!.positionMs, 5000);
      expect(
        await device.db.select(device.db.episodeArchive).get(),
        hasLength(1),
      );
      expect(await device.outbox(), isEmpty);
    });

    test('an older remote archive item loses, a newer one wins', () async {
      await device.states.archive(feed, 'g1');
      await device.engine.run();
      server.seedEpisodeArchive(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        archived: false,
        updatedAt: 1,
      );
      await device.sync();
      expect((await device.states.get(feed, 'g1')).archived, isTrue);
      server.seedEpisodeArchive(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        archived: false,
        updatedAt: ms(device.now) + 60000,
      );
      await device.sync();
      expect((await device.states.get(feed, 'g1')).archived, isFalse);
    });

    test('archiving sends an episode_archive item and no state', () async {
      await device.states.archive(feed, 'g1');
      await device.sync();
      final changes = (server.requests.first['changes'] as Map);
      final sent = changes['episode_archive'] as List;
      expect((sent.single as Map)['archived'], isTrue);
      expect((sent.single as Map)['guid'], 'g1');
      expect(changes['episode_states'], isEmpty);
      expect((sent.single as Map).containsKey('position_ms'), isFalse);
    });

    test('an archive item the server would refuse is dropped', () async {
      await device.db
          .into(device.db.episodeArchive)
          .insert(
            EpisodeArchiveCompanion.insert(
              feedUrl: 'ftp://bad.example.com/feed',
              guid: 'g1',
              updatedAt: DateTime.utc(2026, 1, 2),
              deviceId: 'dev',
            ),
          );
      await device.db.enqueueSync(
        SyncKind.episodeArchive,
        episodeStateKey('ftp://bad.example.com/feed', 'g1'),
      );
      await device.sync();
      expect(await device.outbox(), isEmpty);
      expect(
        server.episodeArchive('u1', 'ftp://bad.example.com/feed', 'g1'),
        isNull,
      );
    });

    test('a missing local row is older than anything', () async {
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'new',
        positionMs: 777,
        updatedAt: 0,
        deviceId: 'a',
      );
      await device.sync();
      expect((await state('new'))!.positionMs, 777);
    });

    test('an older remote state changes nothing', () async {
      device.now = device.now.add(const Duration(hours: 1));
      await device.states.savePosition(feed, 'g1', const Duration(seconds: 30));
      await device.engine.run();
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        played: true,
        updatedAt: t0,
      );
      await device.sync();
      final row = (await state('g1'))!;
      expect(row.played, isFalse);
      expect(row.positionMs, 30000);
    });

    test('a tie goes to the greater device id', () async {
      await device.states.savePosition(feed, 'g1', const Duration(seconds: 30));
      await device.engine.run();
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        positionMs: 1,
        updatedAt: t0,
        deviceId: smaller(id),
      );
      await device.sync();
      expect((await state('g1'))!.positionMs, 30000);
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        positionMs: 2,
        updatedAt: t0,
        deviceId: larger(id),
      );
      await device.sync();
      expect((await state('g1'))!.positionMs, 2);
    });

    test('a state for an episode that is not stored is kept', () async {
      server.seedEpisodeState(
        'u1',
        feedUrl: other,
        guid: 'unknown',
        positionMs: 5,
        updatedAt: t0 + 1,
      );
      await device.sync();
      expect((await state('unknown', other))!.positionMs, 5);
    });

    test('an applied state does not announce itself as played', () async {
      final played = <Object>[];
      final sub = device.states.playedEvents.listen(played.add);
      addTearDown(sub.cancel);
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        played: true,
        updatedAt: t0 + 1,
      );
      await device.sync();
      await pumpEventQueue();
      expect(played, isEmpty);
    });
  });

  group('queue', () {
    test(
      'a newer remote queue replaces the rows and takes its stamp',
      () async {
        await device.podcasts.subscribe(feed);
        final p = (await device.podcasts.watchSubscriptions().first).single;
        await device.queue.addLast(p, p.episodes[0]);
        await device.engine.run();
        server.seedQueue(
          'u1',
          items: [(feedKey, 'g2'), (feedKey, 'g1'), (feedKey, 'g2')],
          updatedAt: t0 + 5000,
          deviceId: 'dev-x',
        );
        await device.sync();
        expect(await queueRows(), [(feedKey, 'g2'), (feedKey, 'g1')]);
        final meta = await device.db.select(device.db.queueMeta).getSingle();
        expect(
          meta.updatedAt.toUtc(),
          DateTime.fromMillisecondsSinceEpoch(t0 + 5000, isUtc: true),
        );
        expect(meta.deviceId, 'dev-x');
        expect(await device.outbox(), isEmpty);
        expect(
          [for (final e in await device.queue.watch().first) e.episode.guid],
          ['g2', 'g1'],
        );
      },
    );

    test('an older remote queue changes nothing', () async {
      await device.podcasts.subscribe(feed);
      final p = (await device.podcasts.watchSubscriptions().first).single;
      device.now = device.now.add(const Duration(hours: 1));
      await device.queue.addLast(p, p.episodes[0]);
      await device.engine.run();
      server.seedQueue('u1', items: [(feedKey, 'g2')], updatedAt: t0);
      await device.sync();
      expect(await queueRows(), [(feedKey, 'g1')]);
    });

    test(
      'a tie goes to the greater device id; an empty list is a value',
      () async {
        await device.podcasts.subscribe(feed);
        final p = (await device.podcasts.watchSubscriptions().first).single;
        await device.queue.addLast(p, p.episodes[0]);
        await device.engine.run();
        // Stamps never repeat: the queue's is a few ms after the clock.
        final tie = ms(
          (await device.db.select(device.db.queueMeta).getSingle()).updatedAt
              .toUtc(),
        );
        server.seedQueue(
          'u1',
          items: const [],
          updatedAt: tie,
          deviceId: smaller(id),
        );
        await device.sync();
        expect(await queueRows(), hasLength(1));
        server.seedQueue(
          'u1',
          items: const [],
          updatedAt: tie,
          deviceId: larger(id),
        );
        await device.sync();
        expect(await queueRows(), isEmpty);
      },
    );

    test(
      'entries of a feed not stored yet survive until it is fetched',
      () async {
        server.seedSubscription('u1', feedUrl: other, updatedAt: t0 + 1);
        server.seedQueue(
          'u1',
          items: [(other, 'g1'), (other, 'gone'), (other, 'g2')],
          updatedAt: t0 + 2,
        );
        await device.engine.run();
        expect(await queueRows(), hasLength(3));
        expect(await device.queue.watch().first, isEmpty);

        await device.engine.refreshesDone;
        expect(
          [for (final e in await device.queue.watch().first) e.episode.guid],
          ['g1', 'g2'],
        );
        // The entry its feed no longer lists goes with the next queue write.
        await device.queue.clear();
        expect(await queueRows(), isEmpty);
      },
    );
  });

  group('settings', () {
    test('a newer remote setting writes the value and the stamp', () async {
      server.seedSetting(
        'u1',
        key: 'playback_speed',
        value: 1.75,
        updatedAt: t0 + 10,
        deviceId: 'dev-x',
      );
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 30,
        updatedAt: t0 + 10,
      );
      server.seedSetting(
        'u1',
        key: 'skip_forward_seconds',
        value: 90,
        updatedAt: t0 + 10,
      );
      server.seedSetting(
        'u1',
        key: 'autoplay_queue',
        value: false,
        updatedAt: t0 + 10,
      );
      server.seedSetting(
        'u1',
        key: 'continue_with_podcast',
        value: false,
        updatedAt: t0 + 10,
      );
      server.seedSetting(
        'u1',
        key: 'headset_buttons',
        value: 'episode',
        updatedAt: t0 + 10,
      );
      await device.sync();
      expect(
        await device.settings.watch().first,
        const PlaybackSettings(
          speed: 1.8,
          skipBack: 30,
          skipForward: 90,
          autoplayQueue: false,
          continueWithPodcast: false,
          headsetButtons: HeadsetButtonsMode.episode,
        ),
      );
      final stamp = await (device.db.select(
        device.db.settingStamps,
      )..where((s) => s.key.equals('playback_speed'))).getSingle();
      expect(
        stamp.updatedAt.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(t0 + 10, isUtc: true),
      );
      expect(stamp.deviceId, 'dev-x');
      expect(await device.outbox(), isEmpty);
    });

    test(
      'a setting with no local stamp always loses to a remote one',
      () async {
        await device.db
            .into(device.db.settings)
            .insertOnConflictUpdate(
              SettingsCompanion(
                key: const Value('skip_back_seconds'),
                value: const Value('45'),
              ),
            );
        server.seedSetting(
          'u1',
          key: 'skip_back_seconds',
          value: 10,
          updatedAt: 1,
        );
        await device.sync();
        expect(await device.setting('skip_back_seconds'), '10');
      },
    );

    test('an older remote setting changes nothing', () async {
      device.now = device.now.add(const Duration(hours: 1));
      await device.settings.setSkipBack(45);
      await device.engine.run();
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 10,
        updatedAt: t0,
      );
      await device.sync();
      expect(await device.setting('skip_back_seconds'), '45');
    });

    test('a tie goes to the greater device id', () async {
      await device.settings.setSkipBack(45);
      await device.engine.run();
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 10,
        updatedAt: t0,
        deviceId: smaller(id),
      );
      await device.sync();
      expect(await device.setting('skip_back_seconds'), '45');
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 15,
        updatedAt: t0,
        deviceId: larger(id),
      );
      await device.sync();
      expect(await device.setting('skip_back_seconds'), '15');
    });

    test('unknown keys and invalid values are ignored', () async {
      server.seedSetting('u1', key: 'theme', value: 'dark', updatedAt: t0 + 1);
      server.seedSetting(
        'u1',
        key: 'playback_speed',
        value: 9.0,
        updatedAt: t0 + 1,
      );
      server.seedSetting(
        'u1',
        key: 'skip_back_seconds',
        value: 7,
        updatedAt: t0 + 1,
      );
      server.seedSetting(
        'u1',
        key: 'autoplay_queue',
        value: 'yes',
        updatedAt: t0 + 1,
      );
      server.seedSetting(
        'u1',
        key: 'continue_with_podcast',
        value: 'yes',
        updatedAt: t0 + 1,
      );
      server.seedSetting(
        'u1',
        key: 'headset_buttons',
        value: 'volume',
        updatedAt: t0 + 1,
      );
      await device.sync();
      final keys = {
        for (final s in await device.db.select(device.db.settings).get()) s.key,
      };
      expect(
        keys.difference({
          SyncKeys.cursor,
          SyncKeys.clockOffsetMs,
          SyncKeys.clockSamples,
          SyncKeys.accountId,
          SyncKeys.lastSyncedAt,
          SyncKeys.historyPulled,
          SyncKeys.radioPulled,
          AppDatabase.deviceIdKey,
        }),
        isEmpty,
      );
      expect(await device.db.select(device.db.settingStamps).get(), isEmpty);
    });

    test('device-local settings are never touched', () async {
      await device.settings.setAllowMobileData(true);
      server.seedSetting(
        'u1',
        key: 'allow_mobile_data',
        value: false,
        updatedAt: t0 + 1,
      );
      await device.sync();
      expect(await device.setting('allow_mobile_data'), 'true');
    });
  });

  group('applying never queues', () {
    test('a page of every kind leaves the outbox empty', () async {
      server.seedSubscription('u1', feedUrl: other, updatedAt: t0 + 1);
      server.seedEpisodeState(
        'u1',
        feedUrl: other,
        guid: 'g1',
        updatedAt: t0 + 1,
      );
      server.seedQueue('u1', items: [(other, 'g1')], updatedAt: t0 + 1);
      server.seedSetting(
        'u1',
        key: 'autoplay_queue',
        value: false,
        updatedAt: t0 + 1,
      );
      await device.sync();
      expect(await device.outbox(), isEmpty);
      expect(
        server.requests.every(
          (r) => r['changes'] == null || (r['changes'] as Map).isEmpty,
        ),
        isTrue,
      );
    });
  });
}
