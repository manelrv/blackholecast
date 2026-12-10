import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v20 to v21 (episode order per podcast, D45): `podcast_playback_settings`
/// gets one nullable `episode_sort` column, null in every existing row; no
/// existing value changes (S8).
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('populated v20 to v21 keeps every row and value and adds episode_sort '
      'as null', () async {
    final schema = await verifier.schemaAt(20);
    final raw = schema.rawDatabase;
    raw.execute('''
      INSERT INTO podcast_playback_settings (feed_url, speed, skip_intro_seconds,
        skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters,
        auto_transcribe, updated_at, device_id)
      VALUES
        ('https://a.example.com/feed', 1.5, 30, 15, 'medium', 1, 1, 'always',
         '2026-02-03T04:05:06.000Z', 'dev-1'),
        ('https://b.example.com/feed', NULL, 0, 0, NULL, NULL, NULL, NULL,
         '2026-02-04T04:05:06.000Z', 'dev-2');
      INSERT INTO settings (key, value) VALUES ('podcast_sort', 'oldest'),
        ('playback_speed', '1.25');
    ''');
    List<Map<String, Object?>> rows(String sql) =>
        raw.select(sql).map((r) => Map<String, Object?>.of(r)).toList();
    final settingsBefore = rows(
      'SELECT * FROM podcast_playback_settings ORDER BY feed_url',
    );
    final keysBefore = rows('SELECT * FROM settings ORDER BY key');
    expect(settingsBefore, hasLength(2));

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 21);

    final after =
        (await db
                .customSelect(
                  'SELECT * FROM podcast_playback_settings ORDER BY feed_url',
                )
                .get())
            .map((r) => r.data)
            .toList();
    expect(after, [
      for (final before in settingsBefore) {...before, 'episode_sort': null},
    ]);
    // The device-only order the listener chose is untouched too: it becomes
    // the default when read, nothing is rewritten.
    expect(
      (await db.customSelect('SELECT * FROM settings ORDER BY key').get())
          .map((r) => r.data)
          .toList(),
      keysBefore,
    );
  });

  test('a fresh database is the v21 schema', () async {
    final schema = await verifier.schemaAt(21);
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 21);
  });
}
