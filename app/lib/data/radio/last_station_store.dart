import 'dart:convert';

import '../../domain/last_station.dart';
import '../../domain/radio_favourites.dart';
import '../database/app_database.dart';

/// Where the last station played is kept (device only).
abstract interface class LastStationStore {
  /// The saved station; null when none was saved or the stored value is not a
  /// valid snapshot.
  Future<LastStation?> read();

  Future<void> write(LastStation last);

  Future<void> clear();
}

/// Keeps nothing: the default until the app wires the device store.
class NoLastStationStore implements LastStationStore {
  const NoLastStationStore();

  @override
  Future<LastStation?> read() async => null;

  @override
  Future<void> write(LastStation last) async {}

  @override
  Future<void> clear() async {}
}

/// The `settings` table row [key]: a device preference, never synced (it is
/// not in `SyncedSettings.keys`), no schema change. The value is JSON: the
/// fields a favourite keeps, plus `playedAt` (milliseconds since the epoch).
class SettingsLastStationStore implements LastStationStore {
  SettingsLastStationStore(this._db);

  static const key = 'radio_last_station';

  final AppDatabase _db;

  @override
  Future<LastStation?> read() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row == null ? null : decodeLastStation(row.value);
  }

  @override
  Future<void> write(LastStation last) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: key, value: encodeLastStation(last)),
      );

  @override
  Future<void> clear() =>
      (_db.delete(_db.settings)..where((s) => s.key.equals(key))).go();
}

String encodeLastStation(LastStation last) {
  final s = FavouriteStation.of(last.station);
  return jsonEncode({
    'id': s.id,
    'name': s.name,
    'streamUrl': s.streamUrl,
    'favicon': s.favicon,
    'countryCode': s.countryCode,
    'languages': s.languages,
    'hls': s.hls,
    'playedAt': last.playedAt.millisecondsSinceEpoch,
  });
}

/// The station stored in [text]; null for anything that is not a valid
/// snapshot (malformed JSON, a wrong type, a value a favourite would not
/// accept).
LastStation? decodeLastStation(String text) {
  try {
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic>) return null;
    final languages = json['languages'];
    final playedAt = json['playedAt'];
    if (languages is! List || playedAt is! int) return null;
    final snapshot = FavouriteStation(
      id: json['id'] as String,
      name: json['name'] as String,
      streamUrl: json['streamUrl'] as String,
      favicon: json['favicon'] as String?,
      countryCode: json['countryCode'] as String?,
      languages: [for (final l in languages) l as String],
      hls: json['hls'] as bool,
    );
    if (!snapshot.isValid) return null;
    return LastStation(
      snapshot.toStation(),
      DateTime.fromMillisecondsSinceEpoch(playedAt),
    );
  } on Object {
    return null;
  }
}
