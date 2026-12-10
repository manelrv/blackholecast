import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('schema version is 21', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(db.schemaVersion, 21);
  });

  test('device id is 128-bit lower-case hex', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.deviceId(), matches(RegExp(r'^[0-9a-f]{32}$')));
  });

  test('device id is the same on every read of one database', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.deviceId(), await db.deviceId());
  });

  test('different databases get different device ids', () async {
    final a = AppDatabase(NativeDatabase.memory());
    final b = AppDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    expect(await a.deviceId(), isNot(await b.deviceId()));
  });

  test('device id is stable across reopening the same file', () async {
    final dir = await Directory.systemTemp.createTemp('bhc_db_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/db.sqlite');

    final first = AppDatabase(NativeDatabase(file));
    final id = await first.deviceId();
    await first.close();

    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final second = AppDatabase(NativeDatabase(file));
    addTearDown(second.close);
    expect(await second.deviceId(), id);
  });
}
