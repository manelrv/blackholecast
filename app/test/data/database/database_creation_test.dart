import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart'
    show OpeningDetails, QueryExecutor, QueryExecutorUser, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs [script] and then [sql] on the file with a plain connection, none of
/// drift's schema logic: the setup hook sees the raw handle, so it does the
/// work, keeps the rows and aborts the open (drift would write a version).
Future<List<Map<String, Object?>>> _query(
  File file,
  String sql, {
  String script = '',
}) async {
  var rows = <Map<String, Object?>>[];
  final db = NativeDatabase(
    file,
    setup: (raw) {
      if (script.isNotEmpty) raw.execute(script);
      rows = [for (final r in raw.select(sql)) Map.of(r)];
      raw.close();
      throw const _Done();
    },
  );
  try {
    await db.ensureOpen(_NoUser());
  } on _Done {
    // expected
  }
  return rows;
}

class _Done implements Exception {
  const _Done();
}

class _NoUser implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

Future<int> _userVersion(File file) async =>
    (await _query(file, 'PRAGMA user_version')).first['user_version']! as int;

Future<List<String>> _objects(File file) async => [
  for (final r in await _query(
    file,
    "SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' "
    'ORDER BY name',
  ))
    r['name']! as String,
];

/// What an interrupted creation left on a Windows machine: the first schema
/// entities and `user_version` 0 (or [version] for the negative case).
Future<void> _halfCreate(File file, {int version = 0}) => _query(
  file,
  'SELECT 1',
  script:
      'CREATE TABLE transcript_lines (episode_id TEXT NOT NULL, line TEXT);'
      'CREATE INDEX transcript_lines_episode ON transcript_lines '
      '(episode_id);'
      'PRAGMA user_version = $version;',
);

Future<File> _file() async {
  final dir = await Directory.systemTemp.createTemp('bhc_create_');
  addTearDown(() => dir.delete(recursive: true));
  return File('${dir.path}/db.sqlite');
}

Future<String> _useAndClose(AppDatabase db) async {
  final id = await db.deviceId();
  await db.close();
  return id;
}

void main() {
  setUp(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test('a creation interrupted midway leaves no partial schema and no '
      'version, and the next open creates it whole', () async {
    final file = await _file();

    // A full disk after a few pages: the creation dies midway.
    final broken = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) => raw.execute('PRAGMA max_page_count = 6'),
      ),
    );
    await expectLater(broken.deviceId(), throwsA(anything));
    await broken.close();

    expect(await _objects(file), isEmpty);
    expect(await _userVersion(file), 0);

    await _useAndClose(AppDatabase(NativeDatabase(file)));
    expect(await _userVersion(file), 19);
    expect(await _objects(file), contains('transcript_search'));
  });

  test('a database left at version 0 with some entities is rebuilt', () async {
    final file = await _file();
    await _halfCreate(file);
    expect(await _objects(file), [
      'transcript_lines',
      'transcript_lines_episode',
    ]);

    await _useAndClose(AppDatabase(NativeDatabase(file)));

    expect(await _userVersion(file), 19);
    expect(
      await _objects(file),
      containsAll(['podcasts', 'episodes', 'transcript_search']),
    );
  });

  test('a rebuilt database keeps its data on the next opens', () async {
    final file = await _file();
    await _halfCreate(file);
    final id = await _useAndClose(AppDatabase(NativeDatabase(file)));
    expect(await _useAndClose(AppDatabase(NativeDatabase(file))), id);
  });

  test('a database at a version above 0 is never rebuilt: a missing '
      'object still fails the open as it always did', () async {
    final file = await _file();
    await _halfCreate(file, version: 19);

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    await expectLater(db.deviceId(), throwsA(anything));
    expect(await _userVersion(file), 19);
    expect(await _objects(file), [
      'transcript_lines',
      'transcript_lines_episode',
    ]);
  });

  test('two connections opening a new file at once end with one complete '
      'schema', () async {
    final file = await _file();
    final a = AppDatabase(NativeDatabase(file));
    final b = AppDatabase(NativeDatabase(file));
    addTearDown(a.close);
    addTearDown(b.close);

    final results = await Future.wait([
      a.deviceId().then<Object>((v) => v).catchError((Object e) => e),
      b.deviceId().then<Object>((v) => v).catchError((Object e) => e),
    ]);
    expect(results.whereType<String>(), isNotEmpty);
    expect(await _userVersion(file), 19);
    expect(await _objects(file), contains('transcript_search'));
  });
}
