import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../support/seed_library.dart';

/// Records how many rows the longest `episodes` select returned.
class _Longest extends QueryInterceptor {
  int rows = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    final result = await super.runSelect(executor, sql, args);
    if (sql.toUpperCase().contains('FROM "EPISODES"') && result.length > rows) {
      rows = result.length;
    }
    return result;
  }
}

/// T2b/round 4 of odd/tasks/build-23.md: the database has one connection, so
/// one long query makes every other wait. The full subscriptions read is cut
/// into batches so the episode states (Home's "New episodes") and Home's own
/// query take their turn between them.
void main() {
  late Directory dir;
  late File file;
  late AppDatabase db;
  late _Longest longest;
  late DriftPodcastRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('interleave');
    file = File('${dir.path}/db.sqlite');
    final seed = AppDatabase(NativeDatabase.createInBackground(file));
    await seedLibrary(seed, feeds: 150, perFeed: 400);
    await seed.close();
    longest = _Longest();
    db = AppDatabase(
      NativeDatabase.createInBackground(file).interceptWith(longest),
    );
    repo = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((_) async => throw 'no network'),
        userAgent: 't',
      ),
    );
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'no single episodes query returns more than a few thousand rows',
    () async {
      final all = await repo.watchSubscriptions().first;
      expect(all.fold<int>(0, (n, p) => n + p.episodes.length), 60000);
      expect(longest.rows, lessThanOrEqualTo(3400));
    },
  );

  test('the episode states are not held behind a running full read', () async {
    final states = DriftEpisodeStateRepository(db);
    // Warm the isolate, then time a full read alone.
    await states.watchAll().first;
    final alone = Stopwatch()..start();
    final warm = await repo.watchSubscriptions().first;
    final fullMs = alone.elapsedMilliseconds;
    expect(warm, hasLength(150));
    // A second repository (a cold cache): the full read starts, and a moment
    // later Home asks for the states.
    final cold = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((_) async => throw 'no network'),
        userAgent: 't',
      ),
    );
    final full = Stopwatch()..start();
    final fullDone = cold.watchSubscriptions().first;
    await Future<void>.delayed(const Duration(milliseconds: 15));
    final firstState = Stopwatch()..start();
    await states.watchAll().first;
    final stateMs = firstState.elapsedMilliseconds;
    await fullDone;
    // ignore: avoid_print
    print(
      'full read alone $fullMs ms; states first value $stateMs ms while '
      'a full read ran (${full.elapsedMilliseconds} ms in all)',
    );
    expect(stateMs, lessThan(fullMs ~/ 2));
  });

  test(
    'the batched read gives every feed its episodes in feed order',
    () async {
      final all = await repo.watchSubscriptions().first;
      for (final p in all) {
        final guids = [for (final e in p.episodes) e.guid];
        final i = p.title.substring('Podcast '.length);
        final n = int.parse(i);
        expect(guids, [
          for (var e = 0; e < 400; e++) 'g$n-$e',
        ], reason: p.title);
      }
      expect(
        [for (final Podcast p in all) p.title],
        [
          for (var i = 0; i < 150; i++)
            'Podcast ${i.toString().padLeft(4, '0')}',
        ],
      );
    },
  );
}
