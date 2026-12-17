import '../database/app_database.dart';

/// Where the country of the radio shelves is kept (device only).
abstract interface class RadioCountryStore {
  /// The saved ISO 3166-1 alpha-2 code (upper case); null when none was
  /// chosen (or the stored value is not a code).
  Future<String?> read();

  Future<void> write(String code);
}

/// The `settings` table row [key]: a device preference, never synced (it is
/// not in `SyncedSettings.keys`), no schema change.
class SettingsRadioCountryStore implements RadioCountryStore {
  SettingsRadioCountryStore(this._db);

  static const key = 'radio_country';

  final AppDatabase _db;

  @override
  Future<String?> read() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    final value = row?.value;
    return value != null && isCountryCode(value) ? value : null;
  }

  @override
  Future<void> write(String code) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: code));
}

final _code = RegExp(r'^[A-Z]{2}$');

/// Whether [value] is an upper-case ISO 3166-1 alpha-2 code.
bool isCountryCode(String value) => _code.hasMatch(value);
