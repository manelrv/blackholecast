import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v19 to v20 (large feeds, D43): `podcasts` gets `episode_cap` and
/// `feed_episode_count`, null in every existing row.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('populated v19 to v20 keeps every row and value and adds the two '
      'columns as null', () async {
    final schema = await verifier.schemaAt(19);
    final raw = schema.rawDatabase;
    raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials, etag, last_modified, body_hash)
      VALUES ('https://a.example.com/feed','Alpha','episodic',
        '2026-01-02T03:04:05.000Z','2026-02-03T04:05:06.000Z','dev-1',2,0,
        '"e1"','Mon, 01 Jan 2026','h1');
      INSERT INTO episodes (feed_url, guid, feed_index, title, enclosure_url,
        type, transcripts)
      VALUES ('https://a.example.com/feed','g1',0,'One',
        'https://cdn.example.com/1.mp3','full','[]');
    ''');
    final podcastsBefore = raw
        .select('SELECT * FROM podcasts')
        .map((r) => Map<String, Object?>.of(r))
        .toList();
    final episodesBefore = raw
        .select('SELECT * FROM episodes')
        .map((r) => Map<String, Object?>.of(r))
        .toList();
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 20);

    final podcasts = (await db.customSelect('SELECT * FROM podcasts').get())
        .map((r) => r.data)
        .toList();
    expect(podcasts, [
      {
        ...podcastsBefore.single,
        'episode_cap': null,
        'feed_episode_count': null,
      },
    ]);
    // The feed cache validators are kept: no feed is downloaded again.
    expect(podcasts.single['etag'], '"e1"');
    expect(
      (await db.customSelect('SELECT * FROM episodes').get())
          .map((r) => r.data)
          .toList(),
      episodesBefore,
    );
  });

  test('a fresh database is the v20 schema', () async {
    final schema = await verifier.schemaAt(20);
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 20);
  });
}
