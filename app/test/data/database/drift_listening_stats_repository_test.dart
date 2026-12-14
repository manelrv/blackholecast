import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_listening_stats_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftListeningStatsRepository stats;
  late DateTime now;
  late String me;

  const feedA = 'https://a.example.com/feed';
  const feedB = 'https://b.example.com/feed';
  Duration s(int seconds) => Duration(seconds: seconds);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 5, 1, 8);
    stats = DriftListeningStatsRepository(db, clock: () => now);
    me = await db.deviceId();
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<List<ListeningStatRow>> rows() =>
      (db.select(db.listeningStats)..orderBy([
            (r) => OrderingTerm.asc(r.day),
            (r) => OrderingTerm.asc(r.feedUrl),
            (r) => OrderingTerm.asc(r.deviceId),
          ]))
          .get();

  /// Another device's row, as sync would have applied it.
  Future<void> other(
    String day,
    String feed, {
    String device = 'dev-2',
    int listened = 0,
    int speed = 0,
    int skip = 0,
    int trim = 0,
  }) => db
      .into(db.listeningStats)
      .insert(
        ListeningStatsCompanion.insert(
          day: day,
          feedUrl: feed,
          deviceId: device,
          listenedMs: Value(listened),
          speedSavedMs: Value(speed),
          skipSavedMs: Value(skip),
          trimSavedMs: Value(trim),
          updatedAt: DateTime.utc(2026, 5, 1),
        ),
      );

  Future<ListeningStats> read(
    StatsRange range, {
    StatsBucket bucket = StatsBucket.day,
  }) => stats.watch(range, bucket: bucket).first;

  group('add', () {
    test('creates this device\'s row, stamped, and queues it', () async {
      await stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse('https://A.example.com:443/feed#x'),
          listened: s(30),
          speedSaved: s(10),
          skipSaved: s(5),
          trimSaved: s(7),
        ),
      ]);
      final r = (await rows()).single;
      expect(r.day, '2026-05-01');
      expect(r.feedUrl, feedA);
      expect(r.deviceId, me);
      expect(
        [r.listenedMs, r.speedSavedMs, r.skipSavedMs, r.trimSavedMs],
        [30000, 10000, 5000, 7000],
      );
      expect(r.updatedAt.isAtSameMomentAs(now), isTrue);
      expect(await outbox(), {
        (SyncKind.listeningStats, '2026-05-01\n$feedA\n$me'),
      });
    });

    test('adds to the counters of the same day, feed and device', () async {
      Future<void> add(int sec) => stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          listened: s(sec),
        ),
      ]);
      await add(30);
      now = now.add(s(60));
      await add(12);
      final r = (await rows()).single;
      expect(r.listenedMs, 42000);
      expect(r.updatedAt.isAtSameMomentAs(now), isTrue);
    });

    test('trim time alone is written and adds up', () async {
      Future<void> add(int sec) => stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          trimSaved: s(sec),
        ),
      ]);
      await add(4);
      await add(3);
      final r = (await rows()).single;
      expect([r.listenedMs, r.trimSavedMs], [0, 7000]);
    });

    test('a negative trim increment is refused and writes nothing', () async {
      await expectLater(
        stats.add([
          StatsIncrement(
            day: '2026-05-01',
            feedUrl: Uri.parse(feedA),
            listened: s(5),
            trimSaved: const Duration(seconds: -1),
          ),
        ]),
        throwsArgumentError,
      );
      expect(await rows(), isEmpty);
      expect(await outbox(), isEmpty);
    });

    test('other days and feeds are other rows, in one transaction', () async {
      await stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          listened: s(1),
        ),
        StatsIncrement(
          day: '2026-05-02',
          feedUrl: Uri.parse(feedA),
          listened: s(2),
        ),
        StatsIncrement(
          day: '2026-05-02',
          feedUrl: Uri.parse(feedB),
          listened: s(3),
        ),
      ]);
      expect(await rows(), hasLength(3));
      expect(await outbox(), hasLength(3));
    });

    test('never touches another device\'s row', () async {
      await other('2026-05-01', feedA, listened: 5000);
      await stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          listened: s(30),
        ),
      ]);
      final all = await rows();
      expect(all, hasLength(2));
      final theirs = all.singleWhere((r) => r.deviceId == 'dev-2');
      expect(theirs.listenedMs, 5000);
      expect(theirs.updatedAt, DateTime.utc(2026, 5, 1));
      expect(await outbox(), {
        (SyncKind.listeningStats, '2026-05-01\n$feedA\n$me'),
      });
    });

    test('nothing to add changes nothing', () async {
      await stats.add(const []);
      await stats.add([
        StatsIncrement(day: '2026-05-01', feedUrl: Uri.parse(feedA)),
      ]);
      expect(await rows(), isEmpty);
      expect(await outbox(), isEmpty);
    });

    test(
      'a negative increment or a bad day is refused and changes nothing',
      () async {
        await expectLater(
          stats.add([
            StatsIncrement(
              day: '2026-05-01',
              feedUrl: Uri.parse(feedA),
              listened: s(5),
            ),
            StatsIncrement(
              day: '2026-05-01',
              feedUrl: Uri.parse(feedB),
              listened: s(-1),
            ),
          ]),
          throwsArgumentError,
        );
        await expectLater(
          stats.add([
            StatsIncrement(
              day: '2026-5-1',
              feedUrl: Uri.parse(feedA),
              listened: s(5),
            ),
          ]),
          throwsArgumentError,
        );
        expect(await rows(), isEmpty);
        expect(await outbox(), isEmpty);
      },
    );
  });

  group('watch', () {
    test('an empty database is empty statistics', () async {
      final r = await read(StatsRange.all);
      expect(r.isEmpty, isTrue);
      expect(r.total.listened, Duration.zero);
      expect(r.buckets, isEmpty);
      expect(r.podcasts, isEmpty);
      expect(r.episodesFinished, 0);
    });

    test('totals add up this device and the others', () async {
      await stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          listened: s(100),
          speedSaved: s(20),
          skipSaved: s(5),
          trimSaved: s(4),
        ),
      ]);
      await other(
        '2026-05-01',
        feedA,
        listened: 50000,
        speed: 7000,
        skip: 3000,
        trim: 2000,
      );
      await other('2026-05-02', feedB, device: 'dev-3', listened: 10000);
      final r = await read(StatsRange.all);
      expect(r.total.listened, s(160));
      expect(r.total.speedSaved, s(27));
      expect(r.total.skipSaved, s(8));
      expect(r.total.trimSaved, s(6));
      expect(r.total.saved, s(41));
      expect(r.isEmpty, isFalse);
    });

    test('the range is local days, from inclusive to exclusive', () async {
      await other('2026-04-30', feedA, listened: 1000);
      await other('2026-05-01', feedA, listened: 2000);
      await other('2026-05-03', feedA, listened: 4000);
      await other('2026-05-04', feedA, listened: 8000);
      final r = await read(
        StatsRange(from: DateTime(2026, 5, 1), to: DateTime(2026, 5, 4)),
      );
      expect(r.total.listened, s(6));
      final open = await read(StatsRange(from: DateTime(2026, 5, 3)));
      expect(open.total.listened, s(12));
      final upTo = await read(StatsRange(to: DateTime(2026, 5, 2)));
      expect(upTo.total.listened, s(3));
    });

    test('day buckets of a bounded range include the empty days', () async {
      await other('2026-05-02', feedA, listened: 2000);
      await other('2026-05-02', feedB, listened: 1000);
      await other('2026-05-04', feedA, listened: 4000, speed: 500);
      final r = await read(
        StatsRange(from: DateTime(2026, 5, 1), to: DateTime(2026, 5, 8)),
      );
      expect(r.buckets, hasLength(7));
      expect(r.buckets.first.start, DateTime(2026, 5, 1));
      expect(r.buckets.last.start, DateTime(2026, 5, 7));
      expect(
        [for (final b in r.buckets) b.listened.inSeconds],
        [0, 3, 0, 4, 0, 0, 0],
      );
      expect(r.buckets[3].speedSaved, const Duration(milliseconds: 500));
    });

    test('month and year buckets group the days', () async {
      await other('2025-12-31', feedA, listened: 1000);
      await other('2026-01-01', feedA, listened: 2000);
      await other('2026-01-31', feedB, listened: 4000);
      await other('2026-03-15', feedA, listened: 8000);
      final months = await read(StatsRange.all, bucket: StatsBucket.month);
      expect(
        [for (final b in months.buckets) b.start],
        [DateTime(2025, 12), DateTime(2026, 1), DateTime(2026, 3)],
      );
      expect([for (final b in months.buckets) b.listened.inSeconds], [1, 6, 8]);
      final years = await read(StatsRange.all, bucket: StatsBucket.year);
      expect(
        [for (final b in years.buckets) b.start],
        [DateTime(2025), DateTime(2026)],
      );
      expect([for (final b in years.buckets) b.listened.inSeconds], [1, 14]);
      final bounded = await read(
        StatsRange(from: DateTime(2026, 1), to: DateTime(2027)),
        bucket: StatsBucket.month,
      );
      expect(bounded.buckets, hasLength(12));
      expect(bounded.buckets[1].listened, Duration.zero);
      expect(bounded.buckets[2].listened.inSeconds, 8);
    });

    test('podcasts are ranked by time listened across devices', () async {
      await other('2026-05-01', feedA, listened: 10000);
      await other('2026-05-01', feedB, listened: 5000);
      await other(
        '2026-05-02',
        feedB,
        device: 'dev-3',
        listened: 8000,
        skip: 1000,
      );
      await other('2026-05-03', 'https://c.example.com/feed', skip: 2000);
      final r = await read(StatsRange.all);
      expect(
        [for (final p in r.podcasts) p.feedUrl.toString()],
        [feedB, feedA, 'https://c.example.com/feed'],
      );
      expect(r.podcasts.first.listened, s(13));
      expect(r.podcasts.first.skipSaved, s(1));
      expect(r.podcasts.first.speedSaved, Duration.zero);
    });

    test('a podcast with the same time is ordered by title', () async {
      await other('2026-05-01', feedB, listened: 1000);
      await other('2026-05-01', feedA, listened: 1000);
      await db
          .into(db.listeningHistory)
          .insert(
            ListeningHistoryCompanion.insert(
              feedUrl: feedA,
              guid: 'g',
              listenedAt: DateTime.utc(2026, 5, 1),
              episodeTitle: 'E',
              podcastTitle: 'Zulu',
              enclosureUrl: 'https://cdn.example.com/g.mp3',
              updatedAt: DateTime.utc(2026, 5, 1),
              deviceId: 'dev-2',
            ),
          );
      await db
          .into(db.listeningHistory)
          .insert(
            ListeningHistoryCompanion.insert(
              feedUrl: feedB,
              guid: 'g',
              listenedAt: DateTime.utc(2026, 5, 1),
              episodeTitle: 'E',
              podcastTitle: 'Alpha',
              enclosureUrl: 'https://cdn.example.com/g.mp3',
              updatedAt: DateTime.utc(2026, 5, 1),
              deviceId: 'dev-2',
            ),
          );
      final r = await read(StatsRange.all);
      expect([for (final p in r.podcasts) p.title], ['Alpha', 'Zulu']);
    });

    test('a title stored with raw HTML entities reads decoded (I33)', () async {
      await other('2026-05-01', feedA, listened: 2000);
      await other('2026-05-01', feedB, listened: 1000);
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: feedA,
              title: 'Horizonte &#8211; Iker',
              type: 'episodic',
              addedAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
              deviceId: 'dev-2',
            ),
          );
      await db
          .into(db.listeningHistory)
          .insert(
            ListeningHistoryCompanion.insert(
              feedUrl: feedB,
              guid: 'g',
              listenedAt: DateTime.utc(2026, 5, 1),
              episodeTitle: 'E',
              podcastTitle: 'Tom &amp; Jerry',
              enclosureUrl: 'https://cdn.example.com/g.mp3',
              updatedAt: DateTime.utc(2026, 5, 1),
              deviceId: 'dev-2',
            ),
          );
      final r = await read(StatsRange.all);
      expect(
        {for (final p in r.podcasts) p.feedUrl.toString(): p.title},
        {feedA: 'Horizonte \u2013 Iker', feedB: 'Tom & Jerry'},
      );
    });

    test('the title and cover come from the subscription, else the history, '
        'else the host', () async {
      await other('2026-05-01', feedA, listened: 3000);
      await other('2026-05-01', feedB, listened: 2000);
      await other('2026-05-01', 'https://c.example.com/feed', listened: 1000);
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: feedA,
              title: 'Subscribed A',
              imageUrl: const Value('https://img.example.com/a.jpg'),
              type: 'episodic',
              addedAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
              deviceId: 'dev-2',
            ),
          );
      Future<void> hist(String feed, String guid, String title, DateTime at) =>
          db
              .into(db.listeningHistory)
              .insert(
                ListeningHistoryCompanion.insert(
                  feedUrl: feed,
                  guid: guid,
                  listenedAt: at,
                  episodeTitle: 'E',
                  podcastTitle: title,
                  imageUrl: const Value('https://img.example.com/h.jpg'),
                  enclosureUrl: 'https://cdn.example.com/$guid.mp3',
                  updatedAt: at,
                  deviceId: 'dev-2',
                ),
              );
      await hist(feedA, 'g', 'History A', DateTime.utc(2026, 5, 1));
      await hist(feedB, 'old', 'Old B', DateTime.utc(2026, 4, 1));
      await hist(feedB, 'new', 'New B', DateTime.utc(2026, 5, 1));
      final r = await read(StatsRange.all);
      final byFeed = {for (final p in r.podcasts) p.feedUrl.toString(): p};
      expect(byFeed[feedA]!.title, 'Subscribed A');
      expect(
        byFeed[feedA]!.imageUrl,
        Uri.parse('https://img.example.com/a.jpg'),
      );
      expect(byFeed[feedB]!.title, 'New B');
      expect(
        byFeed[feedB]!.imageUrl,
        Uri.parse('https://img.example.com/h.jpg'),
      );
      expect(byFeed['https://c.example.com/feed']!.title, 'c.example.com');
      expect(byFeed['https://c.example.com/feed']!.imageUrl, isNull);
    });

    test(
      'an unsubscribed podcast keeps its time and falls back to history',
      () async {
        await other('2026-05-01', feedA, listened: 3000);
        await db
            .into(db.podcasts)
            .insert(
              PodcastsCompanion.insert(
                feedUrl: feedA,
                title: 'Gone',
                type: 'episodic',
                addedAt: DateTime.utc(2026),
                removed: const Value(true),
                updatedAt: DateTime.utc(2026),
                deviceId: 'dev-2',
              ),
            );
        final r = await read(StatsRange.all);
        expect(r.podcasts.single.listened, s(3));
        expect(r.podcasts.single.title, 'Gone');
      },
    );

    test(
      'episodes finished are the played marks inside the local range',
      () async {
        Future<void> played(String guid, DateTime? at, {bool played = true}) =>
            db
                .into(db.episodeStates)
                .insert(
                  EpisodeStatesCompanion.insert(
                    feedUrl: feedA,
                    guid: guid,
                    played: Value(played),
                    playedAt: Value(at?.toUtc()),
                    updatedAt: DateTime.utc(2026),
                    deviceId: 'dev-2',
                  ),
                );
        await played('before', DateTime(2026, 4, 30, 23, 59));
        await played('first', DateTime(2026, 5, 1, 0, 0));
        await played('last', DateTime(2026, 5, 3, 23, 59));
        await played('after', DateTime(2026, 5, 4, 0, 0));
        await played('unplayed', DateTime(2026, 5, 2), played: false);
        await played('no-time', null);
        final r = await read(
          StatsRange(from: DateTime(2026, 5, 1), to: DateTime(2026, 5, 4)),
        );
        expect(r.episodesFinished, 2);
        expect((await read(StatsRange.all)).episodesFinished, 4);
        expect(r.isEmpty, isFalse, reason: 'finished episodes alone count');
      },
    );

    test('emits again after a change', () async {
      final seen = <Duration>[];
      final sub = stats
          .watch(StatsRange.all)
          .listen((r) => seen.add(r.total.listened));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          listened: s(30),
        ),
      ]);
      await pumpEventQueue();
      expect(seen.first, Duration.zero);
      expect(seen.last, s(30));
    });

    test('emits after a change that no episode state watcher sees, while one '
        'is already listening', () async {
      // Drift shares change streams by SQL: this one must not ride on the
      // episode state watcher's stream (it reads other tables).
      final states = DriftEpisodeStateRepository(db)
          .watchPodcast(Uri.parse(feedA))
          .listen((_) {});
      addTearDown(states.cancel);
      await pumpEventQueue();
      final seen = <Duration>[];
      final sub = stats
          .watch(StatsRange.all)
          .listen((r) => seen.add(r.total.listened));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await stats.add([
        StatsIncrement(
          day: '2026-05-01',
          feedUrl: Uri.parse(feedA),
          listened: s(30),
        ),
      ]);
      await pumpEventQueue();
      expect(seen, [Duration.zero, s(30)]);
    });
  });
}
