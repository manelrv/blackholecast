import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

void main() {
  test('populated v13 to v14 keeps every table and row, adds two empty '
      'folder tables', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(13);
    final raw = schema.rawDatabase;
    const feedA = 'https://a.example.com/feed';
    raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO smart_lists (id, name, colour, definition_json, removed,
        updated_at, device_id)
      VALUES ('3f2504e0-4f89-41d3-9a0c-0305e82c3301','Morning','sky','{}',0,
        '2026-02-09T00:00:00.000Z','dev-1');
      INSERT INTO podcast_playback_settings (feed_url, speed, skip_intro_seconds,
        skip_outro_seconds, trim_level, voice_boost, updated_at, device_id)
      VALUES ('$feedA',1.5,10,20,'medium',1,'2026-02-03T04:05:06.000Z','dev-1');
    ''');
    const tableQuery =
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name NOT LIKE 'sqlite_%' ORDER BY name";
    final names = raw
        .select(tableQuery)
        .map((row) => row['name'] as String)
        .toList();
    expect(names, hasLength(18));
    expect(names, isNot(contains('folders')));
    final columns = {
      for (final t in names)
        t: raw.select('PRAGMA table_info($t)').map((r) => r['name']).join(', '),
    };
    final before = {
      for (final t in names)
        t: raw
            .select('SELECT ${columns[t]} FROM $t ORDER BY rowid')
            .map((r) => Map<String, Object?>.of(r))
            .toList(),
    };
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 14);
    expect(
      (await db.customSelect(tableQuery).get()).map((r) => r.data['name']),
      [...names, 'folders', 'podcast_folders']..sort(),
    );
    for (final t in ['podcasts', 'settings', 'sync_outbox', 'smart_lists']) {
      expect(before[t], isNotEmpty, reason: t);
      final after = await db
          .customSelect('SELECT ${columns[t]} FROM $t ORDER BY rowid')
          .get();
      expect(after.map((r) => r.data), before[t], reason: t);
    }
    expect(await db.select(db.folders).get(), isEmpty);
    expect(await db.select(db.podcastFolders).get(), isEmpty);
    // Every podcast is loose: nothing was backfilled or queued.
    expect(await db.select(db.syncOutbox).get(), hasLength(1));
  });

  test('a fresh install creates the folder tables', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(14);
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 14);
    expect(await db.select(db.folders).get(), isEmpty);
  });
}
