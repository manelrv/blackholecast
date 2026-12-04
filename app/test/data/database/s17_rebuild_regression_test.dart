import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _PausedCreation extends AppDatabase {
  _PausedCreation(super.executor, this.selectedCreate, this.resume);

  final Completer<void> selectedCreate;
  final Future<void> resume;

  @override
  MigrationStrategy get migration {
    final original = super.migration;
    return MigrationStrategy(
      onCreate: (m) async {
        selectedCreate.complete();
        await resume;
        await original.onCreate(m);
      },
      onUpgrade: original.onUpgrade,
      beforeOpen: original.beforeOpen,
    );
  }
}

class _RawDone implements Exception {
  const _RawDone();
}

void main() {
  setUp(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  Future<File> file() async {
    final dir = await Directory.systemTemp.createTemp('s17_regression');
    addTearDown(() => dir.delete(recursive: true));
    return File('${dir.path}/db.sqlite');
  }

  test('a stale onCreate preserves the winning opener’s settings', () async {
    final dbFile = await file();
    final selectedCreate = Completer<void>();
    final resume = Completer<void>();
    final stale = _PausedCreation(
      NativeDatabase(dbFile),
      selectedCreate,
      resume.future,
    );
    addTearDown(stale.close);
    final pending = stale.deviceId().then<Object>(
      (id) => id,
      onError: (Object error) => error,
    );
    late final String winnerId;
    try {
      await selectedCreate.future.timeout(const Duration(seconds: 5));
      final winner = AppDatabase(NativeDatabase(dbFile));
      try {
        winnerId = await winner.deviceId();
        await winner
            .into(winner.settings)
            .insert(
              SettingsCompanion.insert(key: 'saved_setting', value: 'keep'),
            );
      } finally {
        await winner.close();
      }
    } finally {
      resume.complete();
    }
    await pending;
    final verify = AppDatabase(NativeDatabase(dbFile));
    addTearDown(verify.close);
    final saved = await (verify.select(
      verify.settings,
    )..where((row) => row.key.equals('saved_setting'))).getSingleOrNull();
    expect(saved?.value, 'keep');
    expect(await verify.deviceId(), winnerId);
  });

  test('a version-0 logical restore cannot silently erase data', () async {
    final dbFile = await file();
    const seed =
        'CREATE TABLE settings(key TEXT NOT NULL PRIMARY KEY, '
        'value TEXT NOT NULL); '
        "INSERT INTO settings VALUES ('device_id', 'original-id'); "
        'CREATE TABLE external_notes(title TEXT); '
        "INSERT INTO external_notes VALUES ('keep');";
    final writer = AppDatabase(
      NativeDatabase(
        dbFile,
        setup: (raw) {
          raw.execute(seed);
          raw.close();
          throw const _RawDone();
        },
      ),
    );
    await expectLater(writer.deviceId(), throwsA(isA<_RawDone>()));
    await writer.close();
    final bytes = dbFile.readAsBytesSync();
    final db = AppDatabase(NativeDatabase(dbFile));
    addTearDown(db.close);
    String? id;
    try {
      id = await db.deviceId();
    } catch (_) {
      expect(dbFile.readAsBytesSync(), bytes);
      return;
    }
    expect(id, 'original-id');
    expect(
      (await db.customSelect('SELECT title FROM external_notes').getSingle())
          .data['title'],
      'keep',
    );
  });
}
