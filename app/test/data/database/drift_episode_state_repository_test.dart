import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
