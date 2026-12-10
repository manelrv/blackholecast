import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

void main() {
  final verifier = SchemaVerifier(GeneratedHelper());
  test('v19 upgrade preserves populated feed and listener state', () async {
    final old = await verifier.schemaAt(19);
    old.rawDatabase.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at, device_id, etag)
      VALUES ('https://example.com/feed', 'Show', 'episodic', '2026-01-01', '2026-01-02', 'd', 'old');
      INSERT INTO episodes (feed_url, guid, feed_index, title, enclosure_url, type, transcripts, first_seen_at)
      VALUES ('https://example.com/feed', 'g1', 0, 'One', 'https://example.com/1.mp3', 'full', '[]', '2026-01-02');
      INSERT INTO episode_states (feed_url, guid, position_ms, played, updated_at, device_id)
      VALUES ('https://example.com/feed', 'g1', 1234, 1, '2026-01-03', 'd');
      INSERT INTO bookmarks (id, feed_url, guid, position_ms, note, created_at, updated_at, device_id)
      VALUES ('b', 'https://example.com/feed', 'g1', 321, 'Keep this', '2026-01-03', '2026-01-03', 'd');
      INSERT INTO listening_history (feed_url, guid, listened_at, episode_title, podcast_title, enclosure_url, updated_at, device_id)
      VALUES ('https://example.com/feed', 'g1', '2026-01-03', 'One', 'Show', 'https://example.com/1.mp3', '2026-01-03', 'd');
    ''');
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'bookmarks',
      'listening_history',
    ];
    final before = {
      for (final table in tables)
        table: old.rawDatabase
            .select('SELECT * FROM $table')
            .map((row) => Map<String, Object?>.of(row))
            .single,
    };
    final db = AppDatabase(old.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 20);
    for (final table in tables) {
      final expected = <String, Object?>{...before[table]!};
      if (table == 'podcasts') {
        expected.addAll({'episode_cap': null, 'feed_episode_count': null});
      }
      expect(
        (await db.customSelect('SELECT * FROM $table').getSingle()).data,
        expected,
        reason: table,
      );
    }
  });

  test('a true blank database creates the full v20 schema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 20);
    expect(
      (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
        'user_version',
      ),
      20,
    );
  });
}
