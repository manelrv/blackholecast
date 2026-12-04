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

  test('a stale onCreate cannot stamp v19 over a v18 schema', () async {
    final dbFile = await file();
    final selected = Completer<void>();
    final resume = Completer<void>();
    final stale = _PausedCreation(
      NativeDatabase(dbFile),
      selected,
      resume.future,
    );
    addTearDown(stale.close);
    final pending = stale.deviceId().then<Object>(
      (id) => id,
      onError: (Object error) => error,
    );

    late final String winnerId;
    late final List<int> bytesBefore;
    try {
      await selected.future.timeout(const Duration(seconds: 5));
      final winner = AppDatabase(NativeDatabase(dbFile));
      try {
        winnerId = await winner.deviceId();
        await winner.transaction(() async {
          for (final table in [
            'podcast_podroll',
            'podcast_people',
            'episode_soundbites',
            'podcast_categories',
          ]) {
            await winner.customStatement('DROP TABLE $table');
          }
          await winner.customStatement('PRAGMA user_version = 18');
        });
      } finally {
        await winner.close();
      }
      bytesBefore = dbFile.readAsBytesSync();
    } finally {
      resume.complete();
    }
    // The stale opener fails visibly instead of stamping v19 over v18.
    expect(await pending, isA<StateError>());
    expect(dbFile.readAsBytesSync(), bytesBefore);

    // The next start migrates normally from 18 to 19.
    final reopened = AppDatabase(NativeDatabase(dbFile));
    addTearDown(reopened.close);
    expect(await reopened.deviceId(), winnerId);
    final row = await reopened
        .customSelect('SELECT COUNT(*) AS n FROM podcast_people')
        .getSingle();
    expect(row.read<int>('n'), 0);
  });
}
