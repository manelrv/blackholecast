import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/local_file_rows.dart';

/// "Finished at" of a file of My files is the raw device clock of its last
/// finish (S9): the auto-deletion counts real time, and nothing about it is
/// synced.
void main() {
  late AppDatabase db;
  late DateTime now;
  late DriftEpisodeStateRepository states;
  final feed = Uri.parse('https://example.com/feed.xml');

  setUp(() async {
    now = DateTime.utc(2026, 12, 19, 12, 0, 0, 123, 456);
    db = AppDatabase(NativeDatabase.memory());
    states = DriftEpisodeStateRepository(db, clock: () => now);
    await insertLocalFile(db, 'f');
  });
  tearDown(() => db.close());

  Future<void> offset(int ms) => db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion(
          key: const Value(SyncKeys.clockOffsetMs),
          value: Value('$ms'),
        ),
      );

  test('a negative or a positive sync offset does not move it', () async {
    for (final ms in [-3600000, 3600000]) {
      await offset(ms);
      await states.markPlayed(localFilesFeedUrl, 'f');
      expect((await states.get(localFilesFeedUrl, 'f')).playedAt, now);
    }
  });

  test('a second finish updates it, and clears the position', () async {
    await states.markPlayed(localFilesFeedUrl, 'f');
    now = now.add(const Duration(days: 8));
    await states.savePosition(
      localFilesFeedUrl,
      'f',
      const Duration(minutes: 2),
    );
    expect(
      (await states.get(localFilesFeedUrl, 'f')).position,
      const Duration(minutes: 2),
    );
    now = now.add(const Duration(minutes: 30));
    await states.markPlayed(localFilesFeedUrl, 'f');
    final state = await states.get(localFilesFeedUrl, 'f');
    expect(state.playedAt, now);
    expect(state.position, Duration.zero);
    expect(state.played, isTrue);
  });

  test('a normal episode keeps its synced time (offset applied)', () async {
    await offset(3600000);
    await states.markPlayed(feed, 'ep');
    expect(
      (await states.get(feed, 'ep')).playedAt,
      now.add(const Duration(hours: 1)).copyWith(microsecond: 0),
    );
  });
}
