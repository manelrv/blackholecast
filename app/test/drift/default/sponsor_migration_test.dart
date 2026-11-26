import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

void main() {
  test('populated v14 to v15 keeps every row, adds the sponsor flag and the '
      'funding columns as null', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(14);
    final raw = schema.rawDatabase;
    const feedA = 'https://a.example.com/feed';
    raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials, etag, last_modified, body_hash)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0,'"e1"','Mon, 01 Jan 2026','h1');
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
    await verifier.migrateAndValidate(db, 15);
    expect(
      (await db.customSelect(tableQuery).get()).map((r) => r.data['name']),
      names,
    );
    // The cache validators are cleared so the next refresh downloads and
    // parses every feed again (it finds the funding link); nothing else of
    // an existing row changes.
    const cleared = {'etag', 'last_modified', 'body_hash'};
    for (final t in ['podcasts', 'podcast_playback_settings']) {
      expect(before[t], isNotEmpty, reason: t);
      final after = await db
          .customSelect('SELECT ${columns[t]} FROM $t ORDER BY rowid')
          .get();
      expect(after.map((r) => r.data), [
        for (final row in before[t]!)
          {
            for (final e in row.entries)
              e.key: t == 'podcasts' && cleared.contains(e.key)
                  ? null
                  : e.value,
          },
      ], reason: t);
    }
    expect(before['podcasts']!.single['etag'], '"e1"');
    final settings = await db.select(db.podcastPlaybackSettings).getSingle();
    expect(settings.skipSponsorChapters, isNull);
    final podcast = await db.select(db.podcasts).getSingle();
    expect([podcast.fundingUrl, podcast.fundingText], [null, null]);
  });
}
