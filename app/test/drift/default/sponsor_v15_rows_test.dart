import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

void main() {
  test('v14 to v15: populated rows in all 20 tables survive', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(14);
    final raw = schema.rawDatabase;
    const tables =
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name";
    final names = raw.select(tables).map((r) => r['name'] as String).toList();
    expect(names, hasLength(20));
    final columns = <String, String>{};
    final before = <String, Map<String, Object?>>{};
    for (final table in names) {
      final info = raw.select('PRAGMA table_info($table)');
      final names = info.map((c) => c['name'] as String).toList();
      columns[table] = names.join(',');
      final sample = [
        for (final c in info)
          switch (c['name']) {
            'feed_url' => 'https://example.test/feed',
            'id' when table == 'folders' => 'folder-1',
            'folder_id' => 'folder-1',
            'day' => '2026-11-26',
            'type' when table == 'podcasts' => 'episodic',
            _ => switch (c['type']) {
              'INTEGER' =>
                (c['name'] == 'id' || '${c['dflt_value']}' == '1') ? 1 : 0,
              'REAL' => 1.5,
              _ => '${c['name']}-$table',
            },
          },
      ];
      raw.execute(
        'INSERT INTO $table (${columns[table]}) VALUES (${List.filled(info.length, '?').join(',')})',
        sample,
      );
      before[table] = Map.of(raw.select('SELECT * FROM $table').single);
    }
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 15);
    expect(
      (await db.customSelect(tables).get()).map((r) => r.data['name']),
      names,
    );
    before['podcasts']!.updateAll(
      (k, v) => {'etag', 'last_modified', 'body_hash'}.contains(k) ? null : v,
    );
    for (final table in names) {
      expect(
        (await db.customSelect('SELECT ${columns[table]} FROM $table').get())
            .map((r) => r.data),
        [before[table]],
        reason: table,
      );
    }
    expect(
      (await db
              .customSelect('SELECT funding_url, funding_text FROM podcasts')
              .get())
          .single
          .data
          .values,
      [null, null],
    );
    expect(
      (await db
              .customSelect(
                'SELECT skip_sponsor_chapters FROM podcast_playback_settings',
              )
              .get())
          .single
          .data
          .values,
      [null],
    );
  });
}
