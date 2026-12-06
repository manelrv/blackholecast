import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/state/first_run.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('the key is local only', () {
    expect(LocalSettings.welcomeSeen, 'welcome_seen');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.welcomeSeen)));
  });

  test('nothing stored reads as not seen, and nothing is written', () async {
    final repo = SettingsWelcomeRepository(db);
    expect(await repo.isSeen(), isFalse);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('marking it seen is stored as true, with no outbox entry', () async {
    final repo = SettingsWelcomeRepository(db);
    await repo.markSeen();
    expect(await repo.isSeen(), isTrue);
    expect(await SettingsWelcomeRepository(db).isSeen(), isTrue);
    final row = await (db.select(
      db.settings,
    )..where((s) => s.key.equals('welcome_seen'))).getSingle();
    expect(row.value, 'true');
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('any other stored value reads as not seen', () async {
    await db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: 'welcome_seen', value: 'maybe'));
    expect(await SettingsWelcomeRepository(db).isSeen(), isFalse);
  });
}
