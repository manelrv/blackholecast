import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/local_file_rows.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late DriftEpisodeStateRepository repository;
  final feed = Uri.parse('https://a.example.com/feed');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 1, 1, 10);
    repository = DriftEpisodeStateRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<List<EpisodeStateRow>> rows() => db.select(db.episodeStates).get();

  Future<void> subscribe(Uri url, {bool removed = false}) => db
      .into(db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: url.toString(),
          title: 'P',
          type: 'episodic',
          addedAt: now,
          removed: Value(removed),
          updatedAt: now,
          deviceId: 'dev',
        ),
      );
  Future<void> stored(Uri url, String guid) => db
      .into(db.episodes)
      .insert(
        EpisodesCompanion.insert(
          feedUrl: url.toString(),
          guid: guid,
          feedIndex: 0,
          title: guid,
          enclosureUrl: 'https://cdn.example.com/$guid.mp3',
          type: 'full',
        ),
      );

  test(
    'an untouched episode has the default state and writes nothing',
    () async {
      expect(await repository.get(feed, 'g1'), const EpisodeState());
      expect(await rows(), isEmpty);
    },
  );

  test('savePosition stores the position and stamps time and device', () async {
    await repository.savePosition(feed, 'g1', const Duration(seconds: 90));

    final state = await repository.get(feed, 'g1');
    expect(state.position, const Duration(seconds: 90));
    expect(state.played, isFalse);
    expect(state.playedAt, isNull);

    final row = (await rows()).single;
    expect(row.updatedAt, now);
    expect(row.updatedAt.isUtc, isTrue);
    expect(row.deviceId, await db.deviceId());
  });

  test('savePosition twice keeps one row and refreshes updated_at', () async {
    await repository.savePosition(feed, 'g1', const Duration(seconds: 10));
    now = DateTime.utc(2026, 1, 1, 11);
    await repository.savePosition(feed, 'g1', const Duration(seconds: 20));

    expect(
      (await repository.get(feed, 'g1')).position,
      const Duration(seconds: 20),
    );
    final row = (await rows()).single;
    expect(row.updatedAt, DateTime.utc(2026, 1, 1, 11));
  });

  test('a negative position is stored as zero', () async {
    await repository.savePosition(feed, 'g1', const Duration(seconds: -5));
    expect((await repository.get(feed, 'g1')).position, Duration.zero);
  });

  test('markPlayed resets the position and sets played_at', () async {
    await repository.savePosition(feed, 'g1', const Duration(seconds: 50));
    now = DateTime.utc(2026, 1, 2, 8, 30);
    await repository.markPlayed(feed, 'g1');

    final state = await repository.get(feed, 'g1');
    expect(state.position, Duration.zero);
    expect(state.played, isTrue);
    expect(state.playedAt, DateTime.utc(2026, 1, 2, 8, 30));
    expect(state.playedAt!.isUtc, isTrue);

    final row = (await rows()).single;
    expect(row.updatedAt, DateTime.utc(2026, 1, 2, 8, 30));
    expect(row.deviceId, await db.deviceId());
  });

  test('markPlayed on an untouched episode creates the state', () async {
    await repository.markPlayed(feed, 'g1');
    expect((await repository.get(feed, 'g1')).played, isTrue);
  });

  test('markUnplayed clears played and played_at, position stays 0, '
      'stamps and queues the state for sync', () async {
    await repository.markPlayed(feed, 'g1');
    now = DateTime.utc(2026, 1, 3, 9);
    await repository.markUnplayed(feed, 'g1');

    final state = await repository.get(feed, 'g1');
    expect(state.played, isFalse);
    expect(state.playedAt, isNull);
    expect(state.position, Duration.zero);

    final row = (await rows()).single;
    expect(row.updatedAt, DateTime.utc(2026, 1, 3, 9));
    expect(row.deviceId, await db.deviceId());
    final queued = await db.select(db.syncOutbox).get();
    expect(queued, isNotEmpty);
  });

  test('markUnplayed on an untouched episode stores an unplayed state and '
      'emits no played event', () async {
    final events = <EpisodeRef>[];
    final sub = repository.playedEvents.listen(events.add);
    await repository.markUnplayed(feed, 'g1');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(await repository.get(feed, 'g1'), const EpisodeState());
    expect(events, isEmpty);
  });

  test('restoreState writes played, played_at and position exactly, stamps '
      'and queues for sync, emits no played event', () async {
    final playedAt = DateTime.utc(2025, 12, 20, 7);
    await repository.savePosition(feed, 'g1', const Duration(seconds: 5));
    await db.delete(db.syncOutbox).go();
    now = DateTime.utc(2026, 1, 3, 9);
    final events = <EpisodeRef>[];
    final sub = repository.playedEvents.listen(events.add);
    final previous = EpisodeState(
      position: const Duration(seconds: 42),
      played: true,
      playedAt: playedAt,
    );
    await repository.restoreState(feed, 'g1', previous);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(await repository.get(feed, 'g1'), previous);
    expect((await rows()).single.updatedAt, now);
    expect(await db.select(db.syncOutbox).get(), isNotEmpty);
    expect(events, isEmpty);
  });

  test('restoreState onlyIfAbsent leaves any stored row untouched and queues '
      'nothing for it', () async {
    await repository.markUnplayed(feed, 'g1');
    await db.delete(db.syncOutbox).go();
    now = DateTime.utc(2026, 1, 3, 9);
    await repository.restoreState(
      feed,
      'g1',
      EpisodeState(played: true, playedAt: now),
      onlyIfAbsent: true,
    );

    expect(await repository.get(feed, 'g1'), const EpisodeState());
    expect(
      (await rows()).single.updatedAt,
      DateTime.utc(2026, 1, 1, 10),
      reason: 'the stored stamp did not move',
    );
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test(
    'restoreState onlyIfAbsent writes an absent row like restoreState',
    () async {
      final playedAt = DateTime.utc(2025, 12, 20, 7);
      final previous = EpisodeState(
        position: const Duration(seconds: 42),
        played: true,
        playedAt: playedAt,
      );
      await repository.restoreState(feed, 'g1', previous, onlyIfAbsent: true);

      expect(await repository.get(feed, 'g1'), previous);
      expect((await rows()).single.updatedAt, now);
      expect(await db.select(db.syncOutbox).get(), isNotEmpty);
    },
  );

  test('savePosition after markPlayed keeps the played flag', () async {
    await repository.markPlayed(feed, 'g1');
    await repository.savePosition(feed, 'g1', const Duration(seconds: 7));

    final state = await repository.get(feed, 'g1');
    expect(state.played, isTrue);
    expect(state.playedAt, now);
    expect(state.position, const Duration(seconds: 7));
  });

  test('states are per episode and per feed', () async {
    final other = Uri.parse('https://b.example.com/feed');
    await repository.savePosition(feed, 'g1', const Duration(seconds: 1));
    await repository.savePosition(feed, 'g2', const Duration(seconds: 2));
    await repository.savePosition(other, 'g1', const Duration(seconds: 3));

    expect(
      (await repository.get(feed, 'g1')).position,
      const Duration(seconds: 1),
    );
    expect(
      (await repository.get(feed, 'g2')).position,
      const Duration(seconds: 2),
    );
    expect(
      (await repository.get(other, 'g1')).position,
      const Duration(seconds: 3),
    );
  });

  test('the feed URL is normalized', () async {
    await repository.savePosition(
      Uri.parse('HTTPS://A.Example.com:443/feed#x'),
      'g1',
      const Duration(seconds: 4),
    );
    expect(
      (await repository.get(feed, 'g1')).position,
      const Duration(seconds: 4),
    );
    expect(await rows(), hasLength(1));
  });

  test(
    'watchPodcast emits the states of one feed and follows writes',
    () async {
      final other = Uri.parse('https://b.example.com/feed');
      await repository.savePosition(other, 'x', const Duration(seconds: 1));
      final emissions = <Map<String, EpisodeState>>[];
      final sub = repository
          .watchPodcast(Uri.parse('https://A.example.com/feed'))
          .listen(emissions.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(emissions.last, isEmpty);

      await repository.savePosition(feed, 'g1', const Duration(seconds: 5));
      await pumpEventQueue();
      expect(emissions.last.keys, ['g1']);
      expect(emissions.last['g1']!.position, const Duration(seconds: 5));

      await repository.markPlayed(feed, 'g1');
      await repository.savePosition(other, 'x', const Duration(seconds: 9));
      await pumpEventQueue();
      expect(emissions.last['g1']!.played, isTrue);
      expect(emissions.last.keys, ['g1']);
    },
  );

  group('playedEvents', () {
    test(
      'emits the episode (normalized feed URL) after markPlayed stored it',
      () async {
        final events = <EpisodeRef>[];
        final sub = repository.playedEvents.listen(events.add);
        await repository.markPlayed(
          Uri.parse('https://A.example.com/feed'),
          'g1',
        );
        await pumpEventQueue();
        expect(events, [EpisodeRef(feed, 'g1')]);
        // Stored before the event: a listener that reads sees played.
        expect((await repository.get(feed, 'g1')).played, isTrue);
        await sub.cancel();
      },
    );

    test('emits only on a real change to played: marking again emits '
        'nothing and leaves the stored state as it was', () async {
      final events = <EpisodeRef>[];
      final sub = repository.playedEvents.listen(events.add);
      await repository.markPlayed(feed, 'g1');
      await repository.markPlayed(feed, 'g1');
      await repository.markPlayed(feed, 'g2');
      await pumpEventQueue();
      expect(events, [EpisodeRef(feed, 'g1'), EpisodeRef(feed, 'g2')]);
      await sub.cancel();
    });

    test('emits for an episode that had progress but was not played', () async {
      await repository.savePosition(feed, 'g1', const Duration(seconds: 9));
      final events = <EpisodeRef>[];
      final sub = repository.playedEvents.listen(events.add);
      await repository.markPlayed(feed, 'g1');
      await pumpEventQueue();
      expect(events, [EpisodeRef(feed, 'g1')]);
      await sub.cancel();
    });

    test('savePosition does not emit', () async {
      final events = <EpisodeRef>[];
      final sub = repository.playedEvents.listen(events.add);
      await repository.savePosition(feed, 'g1', const Duration(seconds: 5));
      await pumpEventQueue();
      expect(events, isEmpty);
      await sub.cancel();
    });
  });

  group('bulk marks', () {
    Future<Set<(String, String)>> outbox() async => {
      for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
    };

    test(
      'markPlayedMany marks each episode played and queues its sync',
      () async {
        await repository.savePosition(feed, 'g1', const Duration(seconds: 30));
        await db.delete(db.syncOutbox).go();
        final events = <EpisodeRef>[];
        final sub = repository.playedEvents.listen(events.add);

        await repository.markPlayedMany(feed, ['g1', 'g2']);
        await pumpEventQueue();

        for (final guid in ['g1', 'g2']) {
          final state = await repository.get(feed, guid);
          expect(state.played, isTrue);
          expect(state.position, Duration.zero);
          expect(state.playedAt, isNotNull);
        }
        expect(await outbox(), {
          ('episode_state', '$feed\ng1'),
          ('episode_state', '$feed\ng2'),
        });
        expect(events.map((e) => e.guid), ['g1', 'g2']);
        await sub.cancel();
      },
    );

    test('markPlayedMany leaves an already played episode untouched', () async {
      await repository.markPlayed(feed, 'g1');
      final before = (await rows()).single;
      await db.delete(db.syncOutbox).go();
      now = now.add(const Duration(hours: 1));

      await repository.markPlayedMany(feed, ['g1']);

      final after = (await rows()).single;
      expect(after.updatedAt, before.updatedAt);
      expect(after.playedAt, before.playedAt);
      expect(await outbox(), isEmpty);
    });

    test(
      'markUnplayedMany clears played and position, and queues sync',
      () async {
        await repository.markPlayed(feed, 'g1');
        await repository.savePosition(feed, 'g2', const Duration(seconds: 40));
        await db.delete(db.syncOutbox).go();

        await repository.markUnplayedMany(feed, ['g1', 'g2']);

        for (final guid in ['g1', 'g2']) {
          expect(await repository.get(feed, guid), const EpisodeState());
        }
        expect(await outbox(), {
          ('episode_state', '$feed\ng1'),
          ('episode_state', '$feed\ng2'),
        });
      },
    );

    test('a long list is written in full, across batches', () async {
      final guids = [for (var i = 0; i < 1200; i++) 'g$i'];
      await repository.markPlayedMany(feed, guids);
      expect((await rows()).where((r) => r.played), hasLength(1200));
      expect(await outbox(), hasLength(1200));
    });

    test('onlyUntouched skips any episode that has stored state', () async {
      await repository.markPlayed(feed, 'played');
      await repository.savePosition(
        feed,
        'started',
        const Duration(minutes: 5),
      );
      final before = {for (final r in await rows()) r.guid: r};
      await db.delete(db.syncOutbox).go();

      await repository.markPlayedMany(feed, [
        'played',
        'started',
        'fresh',
      ], onlyUntouched: true);

      expect((await repository.get(feed, 'fresh')).played, isTrue);
      final after = {for (final r in await rows()) r.guid: r};
      for (final guid in ['played', 'started']) {
        expect(after[guid]!.updatedAt, before[guid]!.updatedAt);
        expect(after[guid]!.positionMs, before[guid]!.positionMs);
        expect(after[guid]!.played, before[guid]!.played);
      }
      expect(await outbox(), {('episode_state', '$feed\nfresh')});
    });

    test('only the given feed is written', () async {
      final other = Uri.parse('https://b.example.com/feed');
      await repository.markPlayed(other, 'g1');
      await repository.markUnplayedMany(feed, ['g1']);
      expect((await repository.get(other, 'g1')).played, isTrue);
    });
  });

  group('archive (S2)', () {
    Future<Set<(String, String)>> outbox() async => {
      for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
    };

    test('a state is not archived until it is', () async {
      await repository.savePosition(feed, 'g1', const Duration(seconds: 3));
      expect((await repository.get(feed, 'g1')).archived, isFalse);
      expect(const EpisodeState(), isNot(const EpisodeState(archived: true)));
    });

    test('archive hides nothing else: position and played stay', () async {
      await repository.savePosition(feed, 'g1', const Duration(seconds: 90));
      await repository.archive(feed, 'g1');
      var state = await repository.get(feed, 'g1');
      expect(state.archived, isTrue);
      expect(state.position, const Duration(seconds: 90));
      expect(state.played, isFalse);

      await repository.markPlayed(feed, 'g2');
      final playedAt = (await repository.get(feed, 'g2')).playedAt;
      await repository.archive(feed, 'g2');
      state = await repository.get(feed, 'g2');
      expect(state.archived, isTrue);
      expect(state.played, isTrue);
      expect(state.playedAt, playedAt);
    });

    Future<List<EpisodeArchiveRow>> archiveRows() =>
        db.select(db.episodeArchive).get();

    test('archiving writes only the archive row, never the state', () async {
      await repository.savePosition(feed, 'g1', const Duration(seconds: 90));
      final before = (await rows()).single;
      await db.delete(db.syncOutbox).go();
      now = DateTime.utc(2026, 1, 3);
      await repository.archive(feed, 'g1');
      final after = (await rows()).single;
      expect(after.positionMs, before.positionMs);
      expect(after.played, before.played);
      expect(after.updatedAt, before.updatedAt);
      expect(after.deviceId, before.deviceId);
      expect(await outbox(), {('episode_archive', '$feed\ng1')});
    });

    test('archiving an untouched episode creates no state row', () async {
      await repository.archive(Uri.parse('HTTPS://A.example.com/feed'), 'g1');
      final state = await repository.get(feed, 'g1');
      expect(state.archived, isTrue);
      expect(state.position, Duration.zero);
      expect(state.played, isFalse);
      expect(await rows(), isEmpty);
      expect(await archiveRows(), hasLength(1));
    });

    test('archive stamps time and device and queues the sync', () async {
      await repository.archive(feed, 'g1');
      final row = (await archiveRows()).single;
      expect(row.archived, isTrue);
      expect(row.updatedAt, now);
      expect(row.deviceId, await db.deviceId());
      expect(await outbox(), {('episode_archive', '$feed\ng1')});
    });

    test('unarchive keeps position and played, stamps and queues', () async {
      await repository.savePosition(feed, 'g1', const Duration(seconds: 40));
      await repository.archive(feed, 'g1');
      await db.delete(db.syncOutbox).go();
      now = DateTime.utc(2026, 1, 3);
      await repository.unarchive(feed, 'g1');
      final state = await repository.get(feed, 'g1');
      expect(state.archived, isFalse);
      expect(state.position, const Duration(seconds: 40));
      final row = (await archiveRows()).single;
      expect(row.archived, isFalse);
      expect(row.updatedAt, now);
      expect(await outbox(), {('episode_archive', '$feed\ng1')});
    });

    test('archiving twice or unarchiving a plain episode changes nothing: '
        'no stamp, no outbox entry, no row', () async {
      await repository.unarchive(feed, 'g1');
      expect(await archiveRows(), isEmpty);
      expect(await outbox(), isEmpty);
      await repository.archive(feed, 'g1');
      await db.delete(db.syncOutbox).go();
      now = DateTime.utc(2026, 1, 3);
      await repository.archive(feed, 'g1');
      expect(
        (await archiveRows()).single.updatedAt,
        DateTime.utc(2026, 1, 1, 10),
      );
      expect(await outbox(), isEmpty);
    });

    test(
      'savePosition and markPlayed keep the flag and never write it',
      () async {
        await repository.archive(feed, 'g1');
        await db.delete(db.syncOutbox).go();
        final stamp = (await archiveRows()).single.updatedAt;
        now = DateTime.utc(2026, 1, 3);
        await repository.savePosition(feed, 'g1', const Duration(seconds: 9));
        expect((await repository.get(feed, 'g1')).archived, isTrue);
        await repository.markPlayed(feed, 'g1');
        final state = await repository.get(feed, 'g1');
        expect(state.archived, isTrue);
        expect(state.played, isTrue);
        expect((await archiveRows()).single.updatedAt, stamp);
        expect(await outbox(), {('episode_state', '$feed\ng1')});
      },
    );

    test('watchPodcast reports the flag and follows archive', () async {
      final emissions = <Map<String, EpisodeState>>[];
      final sub = repository.watchPodcast(feed).listen(emissions.add);
      addTearDown(sub.cancel);
      await repository.archive(feed, 'g1');
      await pumpEventQueue();
      expect(emissions.last['g1']!.archived, isTrue);
      await repository.unarchive(feed, 'g1');
      await pumpEventQueue();
      expect(emissions.last['g1']?.archived ?? false, isFalse);
    });

    test('watchPodcast follows an archive row written by sync', () async {
      final emissions = <Map<String, EpisodeState>>[];
      final sub = repository.watchPodcast(feed).listen(emissions.add);
      addTearDown(sub.cancel);
      await repository.savePosition(feed, 'g1', const Duration(seconds: 5));
      await pumpEventQueue();
      await db
          .into(db.episodeArchive)
          .insert(
            EpisodeArchiveCompanion.insert(
              feedUrl: feed.toString(),
              guid: 'g1',
              updatedAt: now,
              deviceId: 'other',
            ),
          );
      await pumpEventQueue();
      expect(emissions.last['g1']!.archived, isTrue);
      expect(emissions.last['g1']!.position, const Duration(seconds: 5));
    });
  });

  group('watchStarted', () {
    test('lists started, unplayed, unarchived episodes of every feed, '
        'latest state change first, and follows writes', () async {
      final other = Uri.parse('https://b.example.com/feed');
      await subscribe(feed);
      await subscribe(other);
      for (final g in ['old', 'new', 'zero', 'done', 'gone']) {
        await stored(feed, g);
      }
      await stored(other, 'mid');
      await repository.savePosition(feed, 'old', const Duration(seconds: 5));
      now = DateTime.utc(2026, 1, 1, 11);
      await repository.savePosition(other, 'mid', const Duration(seconds: 6));
      now = DateTime.utc(2026, 1, 1, 12);
      await repository.savePosition(feed, 'new', const Duration(seconds: 7));
      await repository.savePosition(feed, 'zero', Duration.zero);
      await repository.savePosition(feed, 'done', const Duration(seconds: 8));
      await repository.markPlayed(feed, 'done');
      await repository.savePosition(feed, 'gone', const Duration(seconds: 9));
      await repository.archive(feed, 'gone');

      final emissions = <List<StartedEpisode>>[];
      final sub = repository.watchStarted().listen(emissions.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(emissions.last.map((s) => s.ref), [
        EpisodeRef(feed, 'new'),
        EpisodeRef(other, 'mid'),
        EpisodeRef(feed, 'old'),
      ]);
      expect(emissions.last.first.position, const Duration(seconds: 7));

      await repository.archive(feed, 'new');
      await pumpEventQueue();
      expect(emissions.last.map((s) => s.ref.guid), ['mid', 'old']);
    });
  });

  group('watchStarted with My files', () {
    test('a file in progress is listed with the episodes, by latest change; '
        'a played one, an unstored id and a file without state are not, and '
        'only stored files count against the limit', () async {
      await subscribe(feed);
      await stored(feed, 'ep');
      await insertLocalFile(db, 'filea');
      await insertLocalFile(db, 'fileb');
      await insertLocalFile(db, 'filec');
      await repository.savePosition(feed, 'ep', const Duration(seconds: 5));
      now = DateTime.utc(2026, 1, 1, 11);
      await repository.savePosition(
        localFilesFeedUrl,
        'filea',
        const Duration(seconds: 6),
      );
      await repository.savePosition(
        localFilesFeedUrl,
        'fileb',
        const Duration(seconds: 7),
      );
      await repository.markPlayed(localFilesFeedUrl, 'fileb');
      // A row that outlived its file (written some other way).
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: localFilesFeedUrlText,
              guid: 'ghost',
              positionMs: const Value(9000),
              updatedAt: DateTime.utc(2026, 1, 1, 12),
              deviceId: 'dev',
            ),
          );

      final started = await repository.watchStarted().first;
      expect(
        [for (final s in started) (s.ref.feedUrl, s.ref.guid)],
        [(localFilesFeedUrl, 'filea'), (feed, 'ep')],
      );
      expect(started.first.position, const Duration(seconds: 6));
    });
  });

  group('watchStarted bounds', () {
    Future<List<StartedEpisode>> started() => repository.watchStarted().first;

    test('at most ten, the most recently changed first, even with many '
        'started episodes', () async {
      await subscribe(feed);
      for (var i = 0; i < 15; i++) {
        await stored(feed, 'g$i');
        now = DateTime.utc(2026, 1, 1, 10, i);
        await repository.savePosition(feed, 'g$i', const Duration(seconds: 5));
      }
      expect((await started()).map((s) => s.ref.guid), [
        for (var i = 14; i >= 5; i--) 'g$i',
      ]);
    });

    test('unsubscribed feeds, unknown feeds and episodes no longer stored '
        'are left out and do not use up the limit', () async {
      final gone = Uri.parse('https://gone.example.com/feed');
      final unknown = Uri.parse('https://unknown.example.com/feed');
      await subscribe(feed);
      await subscribe(gone, removed: true);
      await stored(gone, 'x');
      await stored(unknown, 'y');
      await stored(feed, 'kept');
      // Newest states first: the ones that must not show come first.
      await repository.savePosition(feed, 'kept', const Duration(seconds: 1));
      now = DateTime.utc(2026, 1, 1, 11);
      await repository.savePosition(
        feed,
        'unstored',
        const Duration(seconds: 1),
      );
      await repository.savePosition(gone, 'x', const Duration(seconds: 1));
      await repository.savePosition(unknown, 'y', const Duration(seconds: 1));
      expect((await started()).map((s) => s.ref.guid), ['kept']);
    });
  });
}
