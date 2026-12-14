import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_history_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftHistoryRepository history;
  late DateTime now;

  final feed = Uri.parse('https://A.example.com:443/feed#frag');
  final feedKey = 'https://a.example.com/feed';
  final podcast = Podcast(
    feedUrl: feed,
    title: 'Alpha',
    imageUrl: Uri.parse('https://img.example.com/alpha.jpg'),
  );
  Episode episode(
    String guid, {
    Uri? imageUrl,
    Duration? duration = const Duration(minutes: 42),
  }) => Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
    imageUrl: imageUrl,
    duration: duration,
    publishedAt: DateTime.utc(2026, 4, 1),
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 5, 1, 8);
    history = DriftHistoryRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<List<HistoryEntry>> entries() => history.watch().first;

  test('nothing recorded: empty history, nothing queued', () async {
    expect(await entries(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('a snapshot stored with raw HTML entities reads decoded (I33), the '
      'stored row is not rewritten', () async {
    await db
        .into(db.listeningHistory)
        .insert(
          ListeningHistoryCompanion.insert(
            feedUrl: feedKey,
            guid: 'g1',
            listenedAt: now,
            episodeTitle: 'One &#8211; Two &amp; Three',
            podcastTitle: 'Horizonte &#8211; Iker',
            enclosureUrl: 'https://cdn.example.com/g1.mp3',
            updatedAt: now,
            deviceId: 'dev-1',
          ),
        );
    final e = (await entries()).single;
    expect(e.episodeTitle, 'One \u2013 Two & Three');
    expect(e.podcastTitle, 'Horizonte \u2013 Iker');
    final row = await db.select(db.listeningHistory).getSingle();
    expect(row.podcastTitle, 'Horizonte &#8211; Iker');
    expect(row.episodeTitle, 'One &#8211; Two &amp; Three');
    expect(await outbox(), isEmpty);
  });

  test('record stores one entry with its snapshot and queues it', () async {
    await history.record(podcast, episode('g1'));
    final e = (await entries()).single;
    expect(e.feedUrl, Uri.parse(feedKey));
    expect(e.guid, 'g1');
    expect(e.listenedAt.isAtSameMomentAs(now), isTrue);
    expect(e.episodeTitle, 'Episode g1');
    expect(e.podcastTitle, 'Alpha');
    expect(e.enclosureUrl, Uri.parse('https://cdn.example.com/g1.mp3'));
    expect(e.imageUrl, Uri.parse('https://img.example.com/alpha.jpg'));
    expect(e.duration, const Duration(minutes: 42));
    expect(e.publishedAt, DateTime.utc(2026, 4, 1));
    expect(await outbox(), {
      (SyncKind.history, episodeStateKey(feedKey, 'g1')),
    });
    final row = await db.select(db.listeningHistory).getSingle();
    expect(row.removed, isFalse);
    expect(row.deviceId, await db.deviceId());
  });

  test('the episode image wins over the podcast cover', () async {
    await history.record(
      podcast,
      episode('g1', imageUrl: Uri.parse('https://img.example.com/ep.jpg')),
    );
    expect(
      (await entries()).single.imageUrl,
      Uri.parse('https://img.example.com/ep.jpg'),
    );
  });

  test('a missing image and length are stored as none', () async {
    await history.record(
      Podcast(feedUrl: feed, title: 'Alpha'),
      episode('g1', duration: null),
    );
    final e = (await entries()).single;
    expect(e.imageUrl, isNull);
    expect(e.duration, isNull);
  });

  test('the length falls back to the one the player knows', () async {
    await history.record(
      podcast,
      episode('g1', duration: null),
      duration: const Duration(minutes: 10),
    );
    expect((await entries()).single.duration, const Duration(minutes: 10));
  });

  test('listening again keeps one row and moves it to the top', () async {
    await history.record(podcast, episode('g1'));
    now = now.add(const Duration(hours: 1));
    await history.record(podcast, episode('g2'));
    now = now.add(const Duration(hours: 1));
    await history.record(podcast, episode('g1'));
    final list = await entries();
    expect(list.map((e) => e.guid), ['g1', 'g2']);
    expect(await db.select(db.listeningHistory).get(), hasLength(2));
    expect(list.first.listenedAt.isAtSameMomentAs(now), isTrue);
  });

  test('recording never touches position, played state or downloads', () async {
    final states = DriftEpisodeStateRepository(db);
    await states.savePosition(feed, 'g1', const Duration(minutes: 5));
    final before = await states.get(feed, 'g1');
    await history.record(podcast, episode('g1'));
    await history.remove(feed, 'g1');
    await history.clear();
    expect(await states.get(feed, 'g1'), before);
    expect(await db.select(db.downloads).get(), isEmpty);
  });

  test('remove hides one entry as a tombstone and queues it', () async {
    await history.record(podcast, episode('g1'));
    await history.record(podcast, episode('g2'));
    await db.delete(db.syncOutbox).go();
    now = now.add(const Duration(minutes: 1));
    await history.remove(feed, 'g1');
    expect((await entries()).map((e) => e.guid), ['g2']);
    final rows = await db.select(db.listeningHistory).get();
    expect(rows, hasLength(2));
    expect(rows.singleWhere((r) => r.guid == 'g1').removed, isTrue);
    expect(await outbox(), {
      (SyncKind.history, episodeStateKey(feedKey, 'g1')),
    });
  });

  group('a removed entry keeps only what the tombstone needs', () {
    Future<void> expectScrubbed(String guid) async {
      final r = await (db.select(
        db.listeningHistory,
      )..where((r) => r.guid.equals(guid))).getSingle();
      expect(r.removed, isTrue);
      expect(r.episodeTitle, '');
      expect(r.podcastTitle, '');
      expect(r.imageUrl, '');
      expect(r.enclosureUrl, '');
      expect(r.durationMs, 0);
      expect(r.publishedAt, isNull);
      // Key, stamp and device stay (and the listen time the item carries).
      expect(r.feedUrl, feedKey);
      expect(r.guid, guid);
      // Each tombstone has its own stamp (a clear gives one per entry, 1 ms
      // apart): at the clock or a few milliseconds after it.
      expect(r.updatedAt.isBefore(now), isFalse);
      expect(
        r.updatedAt.difference(now),
        lessThan(const Duration(milliseconds: 10)),
      );
      expect(r.deviceId, await db.deviceId());
      expect(r.listenedAt, isNotNull);
    }

    test('remove scrubs the snapshot of that entry only', () async {
      await history.record(podcast, episode('g1'));
      await history.record(podcast, episode('g2'));
      now = now.add(const Duration(minutes: 1));
      await history.remove(feed, 'g1');
      await expectScrubbed('g1');
      final kept = await (db.select(
        db.listeningHistory,
      )..where((r) => r.guid.equals('g2'))).getSingle();
      expect(kept.episodeTitle, 'Episode g2');
      expect((await entries()).map((e) => e.guid), ['g2']);
    });

    test('clear scrubs every entry it tombstones', () async {
      await history.record(podcast, episode('g1'));
      await history.record(podcast, episode('g3'));
      now = now.add(const Duration(minutes: 1));
      await history.clear();
      await expectScrubbed('g1');
      await expectScrubbed('g3');
      expect(await entries(), isEmpty);
    });
  });

  test('removing an unknown or removed entry changes nothing', () async {
    await history.remove(feed, 'nope');
    await history.record(podcast, episode('g1'));
    await history.remove(feed, 'g1');
    await db.delete(db.syncOutbox).go();
    final stamp = (await db.select(db.listeningHistory).getSingle()).updatedAt;
    await history.remove(feed, 'g1');
    await history.remove(feed, 'nope');
    expect(await outbox(), isEmpty);
    expect((await db.select(db.listeningHistory).getSingle()).updatedAt, stamp);
  });

  test('listening again brings a removed entry back', () async {
    await history.record(podcast, episode('g1'));
    await history.remove(feed, 'g1');
    now = now.add(const Duration(hours: 1));
    await history.record(podcast, episode('g1'));
    final e = (await entries()).single;
    expect(e.guid, 'g1');
    expect(e.listenedAt.isAtSameMomentAs(now), isTrue);
  });

  test('clear tombstones every visible entry and queues each', () async {
    for (final g in ['g1', 'g2', 'g3']) {
      await history.record(podcast, episode(g));
    }
    await history.remove(feed, 'g2');
    await db.delete(db.syncOutbox).go();
    final removedStamp = (await (db.select(
      db.listeningHistory,
    )..where((r) => r.guid.equals('g2'))).getSingle()).updatedAt;
    now = now.add(const Duration(minutes: 5));

    expect(await history.clear(), 2);
    expect(await entries(), isEmpty);
    expect(await db.select(db.listeningHistory).get(), hasLength(3));
    expect(await outbox(), {
      (SyncKind.history, episodeStateKey(feedKey, 'g1')),
      (SyncKind.history, episodeStateKey(feedKey, 'g3')),
    });
    final g2 = await (db.select(
      db.listeningHistory,
    )..where((r) => r.guid.equals('g2'))).getSingle();
    expect(g2.updatedAt, removedStamp, reason: 'already removed: untouched');
  });

  test('clearing an empty history changes nothing', () async {
    expect(await history.clear(), 0);
    expect(await outbox(), isEmpty);
  });

  test('a later listen after a clear brings the entry back', () async {
    await history.record(podcast, episode('g1'));
    await history.clear();
    now = now.add(const Duration(hours: 1));
    await history.record(podcast, episode('g1'));
    expect((await entries()).map((e) => e.guid), ['g1']);
  });

  test('the snapshot stays after the feed drops the episode', () async {
    await history.record(podcast, episode('g1'));
    // The feed no longer lists it; nothing is stored for it.
    expect(await db.select(db.episodes).get(), isEmpty);
    final e = (await entries()).single;
    expect(e.storedEpisode, isNull);
    expect(e.episode.guid, 'g1');
    expect(e.episode.title, 'Episode g1');
    expect(
      e.episode.enclosure.url,
      Uri.parse('https://cdn.example.com/g1.mp3'),
    );
    expect(e.podcast.title, 'Alpha');
    expect(e.podcast.feedUrl, Uri.parse(feedKey));
  });

  Future<void> store({required bool removed}) async {
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feedKey,
            title: 'Alpha (stored)',
            type: 'episodic',
            addedAt: now,
            removed: Value(removed),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );
    await db
        .into(db.episodes)
        .insert(
          EpisodesCompanion.insert(
            feedUrl: feedKey,
            guid: 'g1',
            feedIndex: 0,
            title: 'Episode g1 (stored)',
            enclosureUrl: 'https://cdn.example.com/g1.mp3',
            type: 'full',
          ),
        );
  }

  test(
    'a subscribed podcast that lists the episode plays from the store',
    () async {
      await history.record(podcast, episode('g1'));
      await store(removed: false);
      final e = (await entries()).single;
      expect(e.storedEpisode?.title, 'Episode g1 (stored)');
      expect(e.episode.title, 'Episode g1 (stored)');
      expect(e.podcast.title, 'Alpha (stored)');
      expect(
        e.episodeTitle,
        'Episode g1',
        reason: 'the row shows the snapshot',
      );
    },
  );

  test('after unsubscribing the entry plays from its snapshot', () async {
    await history.record(podcast, episode('g1'));
    await store(removed: true);
    final e = (await entries()).single;
    expect(e.storedEpisode, isNull);
    expect(e.episode.title, 'Episode g1');
    expect(e.podcast.title, 'Alpha');
  });

  test('watch emits again after every change', () async {
    final seen = <List<String>>[];
    final sub = history.watch().listen(
      (l) => seen.add([for (final e in l) e.guid]),
    );
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await history.record(podcast, episode('g1'));
    await pumpEventQueue();
    await history.remove(feed, 'g1');
    await pumpEventQueue();
    expect(seen.last, isEmpty);
    expect(seen.map((l) => l.join(',')), contains('g1'));
  });
}
