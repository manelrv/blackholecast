import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

void main() {
  test(
    'populated v12 to the latest schema retains every table and old column',
    () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final schema = await verifier.schemaAt(12);
      final raw = schema.rawDatabase;
      const feedA = 'https://a.example.com/feed';
      raw.execute(''' 
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
      INSERT INTO podcast_playback_settings VALUES ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO listening_history (feed_url, guid, listened_at,
        episode_title, podcast_title, enclosure_url, updated_at, device_id)
      VALUES ('$feedA','g1','2026-02-07T00:00:00.000Z','One','Alpha',
        'https://cdn.example.com/1.mp3','2026-02-07T00:00:00.000Z','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, updated_at)
      VALUES ('2026-02-07','$feedA','dev-1',1000,200,30,'2026-02-07T00:00:00.000Z');
      INSERT INTO episode_states VALUES
        ('$feedA','g2',0,1,'2026-02-04T05:06:07.000Z','2026-02-04T05:06:07.000Z','dev-2');
      INSERT INTO episode_archive VALUES
        ('$feedA','g2',1,'2026-02-08T00:00:00.000Z','dev-2');
      INSERT INTO smart_lists (id, name, colour, definition_json, removed,
        updated_at, device_id)
      VALUES ('3f2504e0-4f89-41d3-9a0c-0305e82c3301','Morning','sky','{}',0,
        '2026-02-09T00:00:00.000Z','dev-1');
          INSERT INTO bookmarks (id, feed_url, guid, position_ms, note, created_at,
        updated_at, device_id) VALUES ('3f2504e0-4f89-41d3-9a0c-0305e82c3302',
        '$feedA','g1',61000,'keep me','2026-03-01T00:00:00.000Z',
        '2026-03-01T00:00:00.000Z','dev-1');
    ''');
      const tableQuery =
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name";
      final names = raw
          .select(tableQuery)
          .map((row) => row['name'] as String)
          .toList();
      expect(names, hasLength(18));
      final columns = {
        for (final t in names)
          t: raw
              .select('PRAGMA table_info($t)')
              .map((r) => r['name'])
              .join(', '),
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
        ([...names, 'folders', 'podcast_folders']..sort()),
      );
      for (final t in names) {
        expect(before[t], isNotEmpty, reason: t);
        final after = await db
            .customSelect('SELECT ${columns[t]} FROM $t ORDER BY rowid')
            .get();
        expect(after.map((r) => r.data), before[t], reason: t);
      }
      expect((await db.select(db.listeningStats).getSingle()).trimSavedMs, 0);
      final settings = await db.select(db.podcastPlaybackSettings).getSingle();
      expect([settings.trimLevel, settings.voiceBoost], [null, null]);
    },
  );
}
