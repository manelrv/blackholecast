import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// v24 to v25 (S6/S15 of `odd/tasks/i42-local-audio.md`): `local_files` gets
/// `title_from_tags`; a row whose title is its file name without the extension
/// (the fallback) gets false so it can still be completed, every other row true.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());

  test('populated v24 to v25 keeps every row and sets the flag by the title '
      'being the file-name fallback', () async {
    final schema = await verifier.schemaAt(24);
    final raw = schema.rawDatabase;
    String row(String id, String title, String original) =>
        "('$id', '$title', '$original', '$id.mp3', 10, 'audio/mpeg', "
        "'2026-12-19T10:00:00.000Z')";
    raw.execute('''
      INSERT INTO local_files (id, title, original_name, file_name, size_bytes,
        mime_type, added_at)
      VALUES
        ${row('a', 'lode-ivoox185319262', 'lode-ivoox185319262.mp3')},
        ${row('b', 'Tag title', 'lode-ivoox185319262.mp3')},
        ${row('c', 'a.b', 'a.b.mp3')},
        ${row('d', '.mp3', '.mp3')},
        ${row('e', 'Tag title', 'noext')},
        ${row('f', 'noext', 'noext')};
      INSERT INTO settings (key, value) VALUES ('playback_speed', '1.25');
    ''');
    final before = raw
        .select('SELECT * FROM local_files ORDER BY id')
        .map((r) => Map<String, Object?>.of(r))
        .toList();

    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 25);

    final after =
        (await db.customSelect('SELECT * FROM local_files ORDER BY id').get())
            .map((r) => Map<String, Object?>.of(r.data))
            .toList();
    expect(after, hasLength(before.length));
    for (var i = 0; i < before.length; i++) {
      final flag = after[i].remove('title_from_tags');
      expect(after[i], before[i], reason: 'row ${before[i]['id']} unchanged');
      // a, c (the stem keeps inner dots), d (a name that is only an extension
      // is its own stem), f (no extension): the file-name fallback.
      expect(
        flag,
        {'a', 'c', 'd', 'f'}.contains(before[i]['id']) ? 0 : 1,
        reason: 'flag of ${before[i]['id']}',
      );
    }
    expect(
      (await db.customSelect("SELECT value FROM settings").get())
          .single
          .data['value'],
      '1.25',
    );
  });

  test('a row inserted at v25 without the column gets true', () async {
    final db = AppDatabase((await verifier.schemaAt(25)).newConnection());
    addTearDown(db.close);
    await db.customStatement(
      "INSERT INTO local_files (id, title, original_name, file_name, "
      "size_bytes, mime_type, added_at) VALUES "
      "('x', 'T', 'T.mp3', 'x.mp3', 1, 'audio/mpeg', '2026-12-19T10:00:00.000Z')",
    );
    expect((await db.select(db.localFiles).get()).single.titleFromTags, isTrue);
  });
}
