import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Every synced local write records its item in `sync_outbox` in the same
/// transaction (T5, L16); remote-applied writes never do.
/// A stamp within a few milliseconds after [t]: stamps never repeat, so
/// writes under one clock reading are a millisecond apart.
Matcher near(DateTime t) => predicate<DateTime>(
  (d) => !d.isBefore(t) && d.difference(t) < const Duration(milliseconds: 50),
  'within 50 ms after $t',
);

void main() {
  late AppDatabase db;
  late DateTime now;
  late String title;
  late DriftPodcastRepository podcasts;
  late DriftEpisodeStateRepository states;
  late DriftQueueRepository queue;
  late DriftPlaybackSettingsRepository settings;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();

  String xml() =>
      '<?xml version="1.0"?><rss version="2.0"><channel><title>$title</title>'
      '<item><title>One</title><guid>g1</guid>'
      '<enclosure url="https://cdn.example.com/1.mp3" type="audio/mpeg"/>'
      '</item><item><title>Two</title><guid>g2</guid>'
      '<enclosure url="https://cdn.example.com/2.mp3" type="audio/mpeg"/>'
      '</item></channel></rss>';

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 5, 1, 8);
    title = 'Alpha';
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (_) async => http.Response(
            xml(),
            200,
            headers: {'content-type': 'application/rss+xml; charset=utf-8'},
          ),
        ),
        userAgent: 'test',
      ),
      clock: () => now,
    );
    states = DriftEpisodeStateRepository(db, clock: () => now);
    queue = DriftQueueRepository(db, clock: () => now);
    settings = DriftPlaybackSettingsRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<void> clearOutbox() => db.delete(db.syncOutbox).go();

  Future<Podcast> subscribed() async {
    final podcast = await podcasts.subscribe(feed);
    return podcast;
  }

  group('subscriptions', () {
    test('subscribe enqueues the subscription by feed URL', () async {
      await subscribed();
      expect(await outbox(), {(SyncKind.subscription, feedKey)});
    });

    test('subscribing again keeps one row and re-stamps it', () async {
      await subscribed();
      final first = (await db.select(db.syncOutbox).getSingle()).enqueuedAt;
      await subscribed();
      final rows = await db.select(db.syncOutbox).get();
      expect(rows, hasLength(1));
      expect(rows.single.enqueuedAt, greaterThan(first));
    });

    test('unsubscribe enqueues the tombstone', () async {
      await subscribed();
      await clearOutbox();
      await podcasts.unsubscribe(feed);
      expect(await outbox(), {(SyncKind.subscription, feedKey)});
    });

    test('unsubscribing an unknown or removed feed enqueues nothing', () async {
      await podcasts.unsubscribe(feed);
      expect(await outbox(), isEmpty);
      await subscribed();
      await podcasts.unsubscribe(feed);
      await clearOutbox();
      await podcasts.unsubscribe(feed);
      expect(await outbox(), isEmpty);
    });

    test('unsubscribe with queued episodes also enqueues the queue', () async {
      await subscribed();
      final podcast = (await podcasts.watchSubscriptions().first).single;
      await queue.addLast(podcast, podcast.episodes.first);
      await clearOutbox();
      await podcasts.unsubscribe(feed);
      expect(await outbox(), {
        (SyncKind.subscription, feedKey),
        (SyncKind.queue, ''),
      });
    });

    test('a refresh that changes the title enqueues nothing', () async {
      await subscribed();
      await clearOutbox();
      title = 'Alpha, renamed';
      await podcasts.refresh(feed);
      expect(
        (await db.select(db.podcasts).getSingle()).title,
        'Alpha, renamed',
      );
      expect(await outbox(), isEmpty);
    });

    test('a failed subscribe enqueues nothing', () async {
      final failing = DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient((_) async => http.Response('', 500)),
          userAgent: 'test',
        ),
      );
      await expectLater(failing.subscribe(feed), throwsA(anything));
      expect(await outbox(), isEmpty);
    });
  });

  group('episode states', () {
    test('savePosition and markPlayed enqueue one row per episode', () async {
      await states.savePosition(feed, 'g1', const Duration(seconds: 5));
      await states.savePosition(feed, 'g1', const Duration(seconds: 10));
      await states.markPlayed(feed, 'g2');
      expect(await outbox(), {
        (SyncKind.episodeState, '$feedKey\ng1'),
        (SyncKind.episodeState, '$feedKey\ng2'),
      });
      expect(await db.select(db.syncOutbox).get(), hasLength(2));
    });

    test('the outbox row rolls back with the state write', () async {
      await expectLater(
        db.transaction(() async {
          await states.markPlayed(feed, 'g1');
          await states.savePosition(feed, 'g2', const Duration(seconds: 1));
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(await db.select(db.episodeStates).get(), isEmpty);
      expect(await outbox(), isEmpty);
    });
  });

  group('queue', () {
    test('every queue write enqueues the queue, a no-op does not', () async {
      await subscribed();
      final podcast = (await podcasts.watchSubscriptions().first).single;
      final [e1, e2] = podcast.episodes;
      await clearOutbox();
      await queue.clear();
      expect(await outbox(), isEmpty);
      await queue.addLast(podcast, e1);
      expect(await outbox(), {(SyncKind.queue, '')});
      for (final write in <Future<void> Function()>[
        () => queue.playNext(podcast, e2),
        () => queue.move(0, 1),
        () => queue.remove(podcast, e1),
        () => queue.takeFirst(),
        () => queue.clear(),
      ]) {
        await clearOutbox();
        await queue.addLast(podcast, e1);
        await queue.addLast(podcast, e2);
        await clearOutbox();
        await write();
        expect(await outbox(), {(SyncKind.queue, '')});
      }
    });

    test('the outbox row rolls back with a failing queue write', () async {
      await subscribed();
      final podcast = (await podcasts.watchSubscriptions().first).single;
      await clearOutbox();
      await expectLater(
        db.transaction(() async {
          await queue.addLast(podcast, podcast.episodes.first);
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(await db.select(db.queueItems).get(), isEmpty);
      expect(await outbox(), isEmpty);
    });
  });

  group('settings', () {
    test('each synced setting enqueues itself and writes its stamp', () async {
      await settings.setSpeed(1.5);
      await settings.setSkipBack(10);
      await settings.setSkipForward(60);
      await settings.setAutoplayQueue(false);
      await settings.setHeadsetButtons(HeadsetButtonsMode.episode);
      await settings.setContinueWithPodcast(false);
      expect(await outbox(), {
        for (final k in [
          'playback_speed',
          'skip_back_seconds',
          'skip_forward_seconds',
          'autoplay_queue',
          'continue_with_podcast',
          'headset_buttons',
        ])
          (SyncKind.setting, k),
      });
      final device = await db.deviceId();
      final stamps = {
        for (final s in await db.select(db.settingStamps).get())
          s.key: (s.updatedAt.toUtc(), s.deviceId),
      };
      expect(stamps.keys, hasLength(6));
      expect(stamps['playback_speed'], (now, device));
      // One clock reading: stamps never repeat, so each is a millisecond later.
      expect({for (final e in stamps.values) e.$1}, hasLength(6));
      expect(stamps.values.map((e) => e.$1), everyElement(near(now)));
      expect(stamps.values.map((e) => e.$2), everyElement(device));
    });

    test('device-local settings are not synced', () async {
      await settings.setAllowMobileData(true);
      await settings.setNotifyNewEpisodes(true);
      await settings.setDeleteAfterListening(true);
      expect(await outbox(), isEmpty);
      expect(await db.select(db.settingStamps).get(), isEmpty);
    });

    test('a rejected value writes nothing', () async {
      await expectLater(settings.setSkipBack(7), throwsArgumentError);
      expect(await outbox(), isEmpty);
      expect(await db.select(db.settingStamps).get(), isEmpty);
    });

    test('setting a value again re-stamps it', () async {
      await settings.setSpeed(1.5);
      now = now.add(const Duration(minutes: 1));
      await settings.setSpeed(1.5);
      final stamp = await db.select(db.settingStamps).getSingle();
      expect(stamp.updatedAt.toUtc(), now);
    });

    test('values read back as before', () async {
      await settings.setSpeed(1.5);
      await settings.setHeadsetButtons(HeadsetButtonsMode.episode);
      final read = await settings.watch().first;
      expect(read.speed, 1.5);
      expect(read.headsetButtons, HeadsetButtonsMode.episode);
    });
  });

  group('clock offset', () {
    Future<void> setOffset(int ms) => db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion(
            key: const Value(SyncKeys.clockOffsetMs),
            value: Value('$ms'),
          ),
        );

    test('stamps use the local clock plus the stored offset', () async {
      await setOffset(5000);
      final stamped = now.add(const Duration(seconds: 5));
      final device = await db.deviceId();

      await subscribed();
      final row = await db.select(db.podcasts).getSingle();
      expect(row.updatedAt.toUtc(), stamped);
      expect(row.addedAt.toUtc(), stamped);
      // Feed bookkeeping stays on the device clock.
      expect(row.lastRefreshedAt!.toUtc(), now);

      await states.markPlayed(feed, 'g1');
      expect(
        (await db.select(db.episodeStates).getSingle()).updatedAt.toUtc(),
        near(stamped),
      );

      final podcast = (await podcasts.watchSubscriptions().first).single;
      await queue.addLast(podcast, podcast.episodes.first);
      final meta = await db.select(db.queueMeta).getSingle();
      expect(meta.updatedAt.toUtc(), near(stamped));
      expect(meta.deviceId, device);

      await settings.setSpeed(2);
      expect(
        (await db.select(db.settingStamps).getSingle()).updatedAt.toUtc(),
        near(stamped),
      );

      await podcasts.unsubscribe(feed);
      expect(
        (await db.select(db.podcasts).getSingle()).updatedAt.toUtc(),
        near(stamped),
      );
    });

    test('a negative offset moves stamps back', () async {
      await setOffset(-90000);
      await states.markPlayed(feed, 'g1');
      expect(
        (await db.select(db.episodeStates).getSingle()).updatedAt.toUtc(),
        now.subtract(const Duration(seconds: 90)),
      );
    });

    test('no stored offset (or an unreadable one) means zero', () async {
      await states.markPlayed(feed, 'g1');
      await setOffset(0);
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion(
              key: const Value(SyncKeys.clockOffsetMs),
              value: const Value('abc'),
            ),
          );
      await states.markPlayed(feed, 'g2');
      final rows = await db.select(db.episodeStates).get();
      expect(rows.map((r) => r.updatedAt.toUtc()), everyElement(near(now)));
    });
  });

  group('outbox ordering', () {
    test('enqueued_at strictly increases, even with a frozen clock', () async {
      await states.markPlayed(feed, 'g1');
      await states.markPlayed(feed, 'g2');
      await states.markPlayed(feed, 'g1');
      final rows = await db.select(db.syncOutbox).get();
      final at = {for (final r in rows) r.itemKey: r.enqueuedAt};
      expect(at.values.toSet(), hasLength(2));
      expect(at['$feedKey\ng1'], greaterThan(at['$feedKey\ng2']!));
    });
  });
}
