import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart' show Variable, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v15 to v16 (T1 of `odd/tasks/unified-search.md`): the full-text index of
/// the episodes of subscribed podcasts.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final verifier = SchemaVerifier(GeneratedHelper());

  const indexRows =
      'SELECT feed_url, guid, title, notes FROM episode_search '
      'ORDER BY feed_url, guid';

  test('v15 to v16 builds the index from subscribed episodes, notes as '
      'plain text, and touches nothing else', () async {
    final schema = await verifier.schemaAt(15);
    final raw = schema.rawDatabase;
    void podcast(String url, {required bool removed}) => raw.execute(
      'INSERT INTO podcasts (feed_url, title, type, added_at, removed, '
      'updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        url,
        'Podcast $url',
        'episodic',
        '2026-01-01T00:00:00.000Z',
        if (removed) 1 else 0,
        '2026-01-01T00:00:00.000Z',
        'dev',
      ],
    );
    void episode(String url, String guid, String title, String? notes) =>
        raw.execute(
          'INSERT INTO episodes (feed_url, guid, feed_index, title, '
          'description, enclosure_url, type) VALUES (?, ?, 0, ?, ?, ?, ?)',
          [url, guid, title, notes, 'https://cdn.test/$guid.mp3', 'full'],
        );
    podcast('https://a.test/feed', removed: false);
    podcast('https://gone.test/feed', removed: true);
    episode(
      'https://a.test/feed',
      'g1',
      'La Canción',
      '<p>Hablamos de <b>Ni&ntilde;os</b> &amp; m&uacute;sica</p><p>Fin</p>',
    );
    episode('https://a.test/feed', 'g2', 'Sin notas', null);
    episode('https://gone.test/feed', 'g3', 'Dado de baja', '<p>x</p>');
    final episodesBefore = raw.select('SELECT * FROM episodes').toList();
    final podcastsBefore = raw.select('SELECT * FROM podcasts').toList();

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 16);

    final rows = [
      for (final r in await db.customSelect(indexRows).get()) r.data,
    ];
    expect(rows, [
      {
        'feed_url': 'https://a.test/feed',
        'guid': 'g1',
        'title': 'La Canción',
        'notes': 'Hablamos de Niños & música\n\nFin',
      },
      {
        'feed_url': 'https://a.test/feed',
        'guid': 'g2',
        'title': 'Sin notas',
        'notes': '',
      },
    ]);
    final found = await db
        .customSelect(
          "SELECT guid FROM episode_search WHERE episode_search MATCH 'ninos'",
        )
        .get();
    expect([for (final r in found) r.data['guid']], ['g1']);
    expect(
      [
        for (final r in await db.customSelect('SELECT * FROM episodes').get())
          r.data,
      ],
      [for (final r in episodesBefore) Map<String, Object?>.of(r)],
    );
    expect(
      [
        for (final r in await db.customSelect('SELECT * FROM podcasts').get())
          r.data,
      ],
      [for (final r in podcastsBefore) Map<String, Object?>.of(r)],
    );
  });

  test('v15 to v16 with no subscriptions leaves an empty index', () async {
    final schema = await verifier.schemaAt(15);
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 16);
    expect(await db.customSelect(indexRows).get(), isEmpty);
  });

  test(
    'a fresh install creates exactly the v16 schema with an empty index',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 16);
      expect(await db.customSelect(indexRows).get(), isEmpty);
    },
  );

  test('the index ignores accents and case', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.customStatement(
      "INSERT INTO episode_search (feed_url, guid, title, notes) "
      "VALUES ('f', 'g', 'Canción ÁRBOL', '')",
    );
    for (final q in ['cancion', 'arbol', 'CANCIÓN', 'árbol']) {
      final rows = await db
          .customSelect(
            'SELECT guid FROM episode_search WHERE episode_search MATCH ?',
            variables: [Variable<String>(q)],
          )
          .get();
      expect(rows, hasLength(1), reason: q);
    }
  });

  test('a failed backfill leaves no index tables behind', () async {
    final schema = await verifier.schemaAt(15);
    final raw = schema.rawDatabase;
    // A view without the notes column makes the backfill query fail.
    raw.execute(
      'CREATE TEMP VIEW episodes AS '
      'SELECT feed_url, guid, title FROM main.episodes',
    );
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await expectLater(db.customSelect('SELECT 1').get(), throwsA(anything));
    expect(
      raw.select(
        "SELECT name FROM main.sqlite_schema WHERE name GLOB 'episode_search*'",
      ),
      isEmpty,
    );
    expect(raw.select('PRAGMA main.user_version').single.values.single, 15);
  });
}
