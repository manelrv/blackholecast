import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../support/seed_library.dart';

class _ReadGate extends QueryInterceptor {
  final entered = Completer<void>();
  final release = Completer<void>();
  final batches = <List<Object?>>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    if (sql.contains('FROM "episodes"') && sql.contains('ORDER BY')) {
      batches.add(args);
      if (!entered.isCompleted) {
        entered.complete();
        await release.future;
      }
    }
    return super.runSelect(executor, sql, args);
  }
}

class _StateFailure extends QueryInterceptor {
  _StateFailure(this.table, this.error);
  final String table;
  final Object error;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) async {
    if (sql.contains('FROM "$table"')) throw error;
    return super.runSelect(executor, sql, args);
  }
}

void main() {
  const wait = Duration(seconds: 5);
  for (final table in ['episode_states', 'episode_archive']) {
    test('watchAll forwards the underlying $table read error', () async {
      final error = StateError('database read failed: $table');
      final db = AppDatabase(
        NativeDatabase.memory().interceptWith(_StateFailure(table, error)),
      );
      addTearDown(db.close);
      await expectLater(
        DriftEpisodeStateRepository(db).watchAll().first.timeout(wait),
        throwsA(same(error)),
      );
    });
  }

  test(
    'watchAll emits archive-only changes, states first in map order',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftEpisodeStateRepository(db);
      final url = Uri.parse('https://probe.test/one');
      final playing = EpisodeRef(url, 'a-playing');
      final archived = EpisodeRef(url, 'z-archive');
      final values = <Map<EpisodeRef, EpisodeState>>[];
      final events = StreamController<Map<EpisodeRef, EpisodeState>>();
      final sub = repo.watchAll().listen(events.add, onError: events.addError);
      final it = StreamIterator(events.stream);
      addTearDown(() async {
        await sub.cancel();
        await it.cancel();
        await events.close();
      });
      Future<Map<EpisodeRef, EpisodeState>> next() async {
        expect(await it.moveNext().timeout(wait), isTrue);
        values.add(it.current);
        return it.current;
      }

      expect(await next(), isEmpty);
      await repo.savePosition(url, playing.guid, const Duration(seconds: 8));
      expect((await next()).keys.toList(), [playing]);
      await repo.archive(url, archived.guid);
      final withArchive = await next();
      expect(withArchive.keys.toList(), [playing, archived]);
      expect(withArchive[archived], const EpisodeState(archived: true));
      await repo.unarchive(url, archived.guid);
      expect(await next(), values[1]);
    },
  );

  test(
    'large and empty feeds, a write after sizing, and shared pending reads',
    () async {
      final gate = _ReadGate();
      final db = AppDatabase(NativeDatabase.memory().interceptWith(gate));
      addTearDown(db.close);
      addTearDown(() {
        if (!gate.release.isCompleted) gate.release.complete();
      });
      final repo = DriftPodcastRepository(
        db,
        FeedFetcher(
          userAgent: 'test',
          client: MockClient((_) async => throw StateError('no network')),
        ),
      );
      final at = DateTime.utc(2026, 12, 30, 12);
      const big = 'https://seed.example.com/0';
      const empty = 'https://probe.test/empty';
      const added = 'https://probe.test/added';
      await seedLibrary(
        db,
        feeds: 1,
        perFeed: 3001,
        now: at,
        descriptionBytes: 0,
      );
      for (final (url, title) in [(empty, 'A Empty'), (added, 'Z Added')]) {
        await db
            .into(db.podcasts)
            .insert(
              PodcastsCompanion.insert(
                feedUrl: url,
                title: title,
                type: 'episodic',
                addedAt: at,
                updatedAt: at,
                deviceId: 'test',
              ),
            );
      }
      final stream = repo.watchSubscriptions();
      final persistent = StreamIterator(stream);
      addTearDown(persistent.cancel);
      final first = persistent.moveNext();
      final overlap = stream.first;
      await gate.entered.future.timeout(wait);
      await pumpEventQueue();
      await db
          .into(db.episodes)
          .insert(
            EpisodesCompanion.insert(
              feedUrl: added,
              guid: 'after-sizing',
              feedIndex: 0,
              title: 'After sizing',
              enclosureUrl: 'https://probe.test/after.mp3',
              type: 'full',
            ),
          );
      gate.release.complete();
      expect(await first.timeout(wait), isTrue);
      final a = persistent.current;
      final b = await overlap.timeout(wait);
      expect(a.map((p) => p.feedUrl.toString()).toList(), [empty, big, added]);
      expect(a[0].episodes, isEmpty);
      expect(a[1].episodes.map((e) => e.guid).toList(), [
        for (var i = 0; i < 3001; i++) 'g0-$i',
      ]);
      expect(a[2].episodes.single.guid, 'after-sizing');
      expect(b[1].episodes, same(a[1].episodes));
      expect(await persistent.moveNext().timeout(wait), isTrue);
      final List<Podcast> refreshed = persistent.current;
      expect(refreshed[2].episodes.single.guid, 'after-sizing');
      expect(refreshed[0].episodes, isEmpty);
      expect(refreshed[1].episodes, same(a[1].episodes));
      expect(gate.batches.where((args) => args.contains(big)), hasLength(1));
    },
  );
}
