import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/discover/settings_discover_cache.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('keeps text by key on the device and replaces it', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = SettingsDiscoverCache(db);
    expect(await cache.read('trending|es|'), isNull);
    await cache.write('trending|es|', 'one');
    await cache.write('categories', 'cats');
    await cache.write('trending|es|', 'two');
    expect(await cache.read('trending|es|'), 'two');
    expect(await cache.read('categories'), 'cats');
    // Stored under a device-only prefix: never a synced setting.
    final rows = await db.select(db.settings).get();
    expect(rows, hasLength(2));
    for (final row in rows) {
      expect(row.key, startsWith(LocalSettings.discoverCachePrefix));
      expect(SyncedSettings.keys, isNot(contains(row.key)));
    }
  });
}
