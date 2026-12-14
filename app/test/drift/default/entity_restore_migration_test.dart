import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v21 to v22 (I33): the feed cache validators of every podcast are cleared so
/// the next refresh stores each feed again with the entity-decoding parser.
/// Every other column of every table keeps its value.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('populated v21 to v22 nulls etag, last_modified and body_hash of every '
      'podcast and changes nothing else', () async {
    final schema = await verifier.schemaAt(21);
    final raw = schema.rawDatabase;
    raw.execute('''
      INSERT INTO podcasts (feed_url, title, author, type, added_at, updated_at,
        device_id, revision, uses_credentials, etag, last_modified, body_hash,
        last_refreshed_at, episode_cap, feed_episode_count)
      VALUES
        ('https://a.example.com/feed','Horizonte &#8211; Iker','A &amp; B',
         'episodic','2026-01-02T03:04:05.000Z','2026-02-03T04:05:06.000Z',
         'dev-1',2,1,'"e1"','Mon, 01 Jan 2026','h1','2026-03-01T00:00:00.000Z',
         500,900),
        ('https://b.example.com/feed','Beta',NULL,'serial',
         '2026-01-02T03:04:05.000Z','2026-02-03T04:05:06.000Z','dev-1',0,0,
         NULL,NULL,'h2',NULL,NULL,NULL);
      INSERT INTO episodes (feed_url, guid, feed_index, title, enclosure_url,
        type, transcripts, first_seen_at)
      VALUES ('https://a.example.com/feed','g1',0,'One &#8211; Two',
        'https://cdn.example.com/1.mp3','full','[]','2026-01-02T00:00:00.000Z');
      INSERT INTO episode_states (feed_url, guid, position_ms, played, played_at,
        updated_at, device_id)
      VALUES ('https://a.example.com/feed','g1',1234,1,'2026-01-03T00:00:00.000Z',
        '2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO episode_archive (feed_url, guid, archived, updated_at, device_id)
      VALUES ('https://a.example.com/feed','g1',1,'2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, bytes, total, state,
        created_at, completed_at, auto)
      VALUES ('https://a.example.com/feed','g1','/x/1.mp3',10,10,'done',
        '2026-01-03T00:00:00.000Z','2026-01-03T00:00:01.000Z',0);
      INSERT INTO queue_items (feed_url, guid, position, added_at)
      VALUES ('https://a.example.com/feed','g1',0,'2026-01-03T00:00:00.000Z');
      INSERT INTO listening_history (feed_url, guid, listened_at, episode_title,
        podcast_title, enclosure_url, removed, updated_at, device_id)
      VALUES ('https://a.example.com/feed','g1','2026-01-03T00:00:00.000Z',
        'One &#8211; Two','Horizonte &#8211; Iker','https://cdn.example.com/1.mp3',
        0,'2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO bookmarks (id, feed_url, guid, position_ms, note, created_at,
        removed, updated_at, device_id)
      VALUES ('b1','https://a.example.com/feed','g1',321,'Keep',
        '2026-01-03T00:00:00.000Z',0,'2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO podcast_playback_settings (feed_url, speed, updated_at, device_id)
      VALUES ('https://a.example.com/feed',1.5,'2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO podcast_episode_sorts (feed_url, sort, updated_at, device_id)
      VALUES ('https://a.example.com/feed','oldest','2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO folders (id, name, colour, icon, position, removed, updated_at, device_id)
      VALUES ('f1','Folder',1,'book',0,0,'2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO podcast_folders (feed_url, folder_id, updated_at, device_id)
      VALUES ('https://a.example.com/feed','f1','2026-01-03T00:00:00.000Z','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, trim_saved_ms, updated_at)
      VALUES ('2026-01-03','https://a.example.com/feed','dev-1',5000,1,2,3,
        '2026-01-03T00:00:00.000Z');
      INSERT INTO sync_outbox (kind, item_key, enqueued_at)
      VALUES ('episode_state','https://a.example.com/feed\ng1','2026-01-03T00:00:00.000Z');
      INSERT INTO settings (key, value) VALUES ('playback_speed','1.25');
    ''');
    final tables = raw
        .select(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .map((r) => r['name'] as String)
        .toList();
    expect(tables, containsAll(['podcasts', 'downloads', 'listening_stats']));
    String order(String t) => '1';
    final before = {
      for (final t in tables)
        t: raw
            .select('SELECT * FROM $t ORDER BY ${order(t)}')
            .map((r) => Map<String, Object?>.of(r))
            .toList(),
    };
    expect(before['podcasts'], hasLength(2));

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 22);

    for (final t in tables) {
      final rows =
          (await db.customSelect('SELECT * FROM $t ORDER BY ${order(t)}').get())
              .map((r) => r.data)
              .toList();
      final expected = [
        for (final row in before[t]!)
          t == 'podcasts'
              ? {...row, 'etag': null, 'last_modified': null, 'body_hash': null}
              : row,
      ];
      expect(rows, expected, reason: t);
    }
  });
}
