import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v18 to v19 (discovery, D22 phase 4): the podroll, people and soundbite
/// and category tables. The migration creates them empty and clears the feed cache
/// validators, so the next refresh stores what the feeds say.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('populated v18 to v19 keeps every row, adds four empty tables with '
      'their indexes and clears only the feed validators', () async {
    final schema = await verifier.schemaAt(18);
    final raw = schema.rawDatabase;
    const feedA = 'https://a.example.com/feed';
    raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials, etag, last_modified, body_hash)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0,'"e1"','Mon, 01 Jan 2026','h1');
      INSERT INTO episodes (feed_url, guid, feed_index, title, enclosure_url,
        type, transcripts)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full','[]');
    ''');
    const tableQuery =
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name NOT LIKE 'sqlite_%' ORDER BY name";
    final names = raw
        .select(tableQuery)
        .map((row) => row['name'] as String)
        .toList();
    // The tables the test filled; some others have no rowid to order by.
    const plain = ['podcasts', 'episodes'];
    final columns = {
      for (final t in plain)
        t: raw.select('PRAGMA table_info($t)').map((r) => r['name']).join(', '),
    };
    final before = {
      for (final t in plain)
        t: raw
            .select('SELECT ${columns[t]} FROM $t ORDER BY rowid')
            .map((r) => Map<String, Object?>.of(r))
            .toList(),
    };
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 19);

    final after = (await db.customSelect(tableQuery).get())
        .map((r) => r.data['name'] as String)
        .toList();
    expect(after.toSet().difference(names.toSet()), {
      'podcast_podroll',
      'podcast_people',
      'episode_soundbites',
      'podcast_categories',
    });
    expect(names.toSet().difference(after.toSet()), isEmpty);

    // The validators are cleared; nothing else of an existing row changes.
    const cleared = {'etag', 'last_modified', 'body_hash'};
    for (final t in plain) {
      final rows = await db
          .customSelect('SELECT ${columns[t]} FROM $t ORDER BY rowid')
          .get();
      expect(rows.map((r) => r.data), [
        for (final row in before[t]!)
          {
            for (final cell in row.entries)
              cell.key: t == 'podcasts' && cleared.contains(cell.key)
                  ? null
                  : cell.value,
          },
      ], reason: t);
    }
    expect(before['podcasts']!.single['etag'], '"e1"');

    expect(await db.select(db.podcastPodroll).get(), isEmpty);
    expect(await db.select(db.podcastPeople).get(), isEmpty);
    expect(await db.select(db.episodeSoundbites).get(), isEmpty);
    expect(await db.select(db.podcastCategories).get(), isEmpty);
    final indexes =
        (await db
                .customSelect(
                  "SELECT name FROM sqlite_master WHERE type='index' "
                  "AND tbl_name='podcast_people'",
                )
                .get())
            .map((r) => r.data['name']);
    expect(indexes, containsAll(['person_name_key', 'person_href']));
  });

  test('a fresh database is the v19 schema', () async {
    final schema = await verifier.schemaAt(19);
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 19);
  });
}
