import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart' show Variable, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v16 to v17 (T1 of `odd/tasks/transcripts.md`, S4): the full-text index of
/// transcript lines. The migration only creates the (empty) table; the rows
/// are filled lazily at start-up (see `architecture.md`).
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final verifier = SchemaVerifier(GeneratedHelper());

  const lines =
      'SELECT feed_url, guid, start_ms, text FROM transcript_search '
      'ORDER BY feed_url, guid, start_ms';

  test('v16 to v17 adds an empty index and touches nothing else', () async {
    final schema = await verifier.schemaAt(16);
    final raw = schema.rawDatabase;
    raw.execute(
      'INSERT INTO podcasts (feed_url, title, type, added_at, removed, '
      'updated_at, device_id) VALUES (?, ?, ?, ?, 0, ?, ?)',
      [
        'https://a.test/feed',
        'Podcast',
        'episodic',
        '2026-01-01T00:00:00.000Z',
        '2026-01-01T00:00:00.000Z',
        'dev',
      ],
    );
    raw.execute(
      'INSERT INTO episodes (feed_url, guid, feed_index, title, '
      'description, enclosure_url, type) VALUES (?, ?, 0, ?, ?, ?, ?)',
      [
        'https://a.test/feed',
        'g1',
        'La Canción',
        '<p>Notas</p>',
        'https://cdn.test/g1.mp3',
        'full',
      ],
    );
    raw.execute(
      "INSERT INTO episode_search (feed_url, guid, title, notes) "
      "VALUES ('https://a.test/feed', 'g1', 'La Canción', 'Notas')",
    );
    final before = {
      for (final t in ['podcasts', 'episodes', 'episode_search'])
        t: raw.select('SELECT * FROM $t').toList(),
    };

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 17);

    expect(await db.customSelect(lines).get(), isEmpty);
    for (final t in before.keys) {
      expect(
        [
          for (final r in await db.customSelect('SELECT * FROM $t').get())
            r.data,
        ],
        [for (final r in before[t]!) Map<String, Object?>.of(r)],
        reason: t,
      );
    }
  });

  test('a fresh install creates exactly the v17 schema with an empty '
      'transcript index', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 17);
    expect(await db.customSelect(lines).get(), isEmpty);
  });

  test(
    'the index ignores accents and case; the time is not searched',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.customStatement(
        "INSERT INTO transcript_search (feed_url, guid, start_ms, text) "
        "VALUES ('f', 'g', 61000, 'Canción ÁRBOL'), ('f', 'h', NULL, 'otro')",
      );
      for (final q in ['cancion', 'arbol', 'CANCIÓN', 'árbol']) {
        final rows = await db
            .customSelect(
              'SELECT guid, start_ms FROM transcript_search '
              'WHERE transcript_search MATCH ?',
              variables: [Variable<String>(q)],
            )
            .get();
        expect(rows.map((r) => r.data), [
          {'guid': 'g', 'start_ms': 61000},
        ], reason: q);
      }
      final byTime = await db
          .customSelect(
            "SELECT guid FROM transcript_search WHERE transcript_search MATCH '61000'",
          )
          .get();
      expect(byTime, isEmpty);
      final nulls = await db
          .customSelect(
            'SELECT start_ms FROM transcript_search WHERE guid = ?',
            variables: [Variable<String>('h')],
          )
          .get();
      expect(nulls.single.data['start_ms'], isNull);
    },
  );

  test(
    'a failed migration leaves version 16 and no half-built index',
    () async {
      final schema = await verifier.schemaAt(16);
      final raw = schema.rawDatabase;
      // A leftover with the name of one of the index's own tables: creating the
      // index fails halfway.
      raw.execute('CREATE TABLE transcript_search_data (x INTEGER)');
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      await expectLater(db.customSelect('SELECT 1').get(), throwsA(anything));
      expect(
        raw
            .select(
              "SELECT name FROM main.sqlite_schema "
              "WHERE name GLOB 'transcript_search*'",
            )
            .map((r) => r['name']),
        ['transcript_search_data'],
      );
      expect(raw.select('PRAGMA main.user_version').single.values.single, 16);
    },
  );
}
