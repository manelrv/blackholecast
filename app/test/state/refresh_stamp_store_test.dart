import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('the key is local only', () {
    expect(LocalSettings.lastFullRefresh, 'last_full_refresh');
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.lastFullRefresh)));
  });

  test('nothing stored reads as null and nothing is written', () async {
    expect(await SettingsRefreshStampStore(db).read(), isNull);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('a written time survives a new store over the same database, with no '
      'outbox entry', () async {
    final at = DateTime.utc(2026, 12, 30, 9, 30, 15, 123);
    await SettingsRefreshStampStore(db).write(at);
    final read = await SettingsRefreshStampStore(db).read();
    expect(read, at);
    expect(read!.isUtc, isTrue);
    await SettingsRefreshStampStore(db).write(at.add(const Duration(hours: 1)));
    expect(
      await SettingsRefreshStampStore(db).read(),
      at.add(const Duration(hours: 1)),
    );
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('a value that is not a time reads as null', () async {
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: LocalSettings.lastFullRefresh,
            value: 'yesterday',
          ),
        );
    expect(await SettingsRefreshStampStore(db).read(), isNull);
  });
}
