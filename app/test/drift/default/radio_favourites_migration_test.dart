import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v22 to v23 (favourite radio stations, live radio D52, S4.2):
/// `radio_favourites` is created, empty; no existing table or row changes.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('populated v22 to v23 keeps every row and table definition and adds an '
      'empty radio_favourites', () async {
    final schema = await verifier.schemaAt(22);
    final raw = schema.rawDatabase;
    raw.execute('''
      INSERT INTO podcast_playback_settings (feed_url, speed, skip_intro_seconds,
        skip_outro_seconds, trim_level, voice_boost, skip_sponsor_chapters,
        auto_transcribe, updated_at, device_id)
      VALUES
        ('https://a.example.com/feed', 1.5, 30, 15, 'medium', 1, 1, 'always',
         '2026-02-03T04:05:06.000Z', 'dev-1');
      INSERT INTO podcast_episode_sorts (feed_url, sort, updated_at, device_id)
      VALUES ('https://a.example.com/feed', 'longest',
         '2026-02-03T04:05:06.000Z', 'dev-1');
      INSERT INTO folders (id, name, colour, icon, position, removed,
        updated_at, device_id)
      VALUES ('8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64', 'News', 'sky', 'news', 0,
         0, '2026-02-03T04:05:06.000Z', 'dev-1');
      INSERT INTO settings (key, value) VALUES ('playback_speed', '1.25');
      INSERT INTO sync_outbox (kind, item_key, enqueued_at)
      VALUES ('podcast_settings', 'https://a.example.com/feed', 1);
    ''');
    const tables = [
      'podcast_playback_settings',
      'podcast_episode_sorts',
      'folders',
      'settings',
      'sync_outbox',
    ];
    List<Map<String, Object?>> rows(String sql) =>
        raw.select(sql).map((r) => Map<String, Object?>.of(r)).toList();
    final before = {
      for (final t in tables) t: rows('SELECT * FROM $t ORDER BY 1'),
    };
    final definitions = rows(
      "SELECT name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' "
      'ORDER BY name',
    );
    for (final t in tables) {
      expect(before[t], isNotEmpty, reason: '$t has a row');
    }

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 23);

    for (final t in tables) {
      expect(
        (await db.customSelect('SELECT * FROM $t ORDER BY 1').get())
            .map((r) => r.data)
            .toList(),
        before[t],
        reason: '$t is not altered',
      );
    }
    final after = (await db
        .customSelect(
          "SELECT name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' "
          'ORDER BY name',
        )
        .get());
    final added = [
      for (final r in after)
        if (!definitions.any((d) => d['name'] == r.data['name']))
          r.data['name'],
    ];
    expect(added, ['radio_favourites']);
    expect(
      [
        for (final r in after)
          if (r.data['name'] != 'radio_favourites') r.data,
      ],
      definitions,
      reason: 'every existing table, index and trigger is unchanged',
    );
    expect(
      await db.customSelect('SELECT * FROM radio_favourites').get(),
      isEmpty,
    );
    expect(await db.select(db.radioFavourites).get(), isEmpty);
  });
}
