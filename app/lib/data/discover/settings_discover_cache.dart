import '../../domain/discover.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart';

/// The Discover cache in the device's `settings` table, under
/// [LocalSettings.discoverCachePrefix]: never synced.
class SettingsDiscoverCache implements DiscoverCacheStore {
  SettingsDiscoverCache(this._db);

  final AppDatabase _db;

  static String _key(String name) =>
      '${LocalSettings.discoverCachePrefix}$name';

  @override
  Future<String?> read(String key) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_key(key)))).getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> write(String key, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: _key(key), value: value),
      );
}
