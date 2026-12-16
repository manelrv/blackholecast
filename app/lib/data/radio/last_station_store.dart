import 'dart:convert';

import '../../domain/last_station.dart';
import '../../domain/radio_favourites.dart';
import '../database/app_database.dart';
import '../database/drift_playback_settings_repository.dart';
import '../database/sync_keys.dart';

/// Where the last station played is kept: the synced setting `last_station`
/// (S4.8.1), so the device opened later offers the station that played last.
abstract interface class LastStationStore {
  /// The saved station; null when none was saved or the stored value is not a
  /// valid snapshot.
  Future<LastStation?> read();

  /// Emits whenever the stored value changes, whoever changed it (a sync that
  /// pulled the value from another device included).
  Stream<void> get changes;

  Future<void> write(LastStation last);

  /// Records that no station played last (an episode played after it), with a
  /// fresh stamp every time, even when a clear is already stored: it must
  /// beat a station another device recorded since.
  Future<void> clear();
}

/// Keeps nothing: the default until the app wires the device store.
class NoLastStationStore implements LastStationStore {
  const NoLastStationStore();

  @override
  Future<LastStation?> read() async => null;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<void> write(LastStation last) async {}

  @override
  Future<void> clear() async {}
}

/// The `settings` table row [key], which is the synced setting `last_station`
/// (it is in `SyncedSettings.syncedKeys`, not in `SyncedSettings.keys`: the
/// data export leaves it out), so no schema change. The value is JSON text:
/// `null` (an episode played after the station, kept so the clear syncs) or
/// the station in the wire form of the setting ([lastStationToJson]). A write
/// is stamped and queued for sync like every setting.
class SettingsLastStationStore implements LastStationStore {
  SettingsLastStationStore(this._db, {DateTime Function()? clock})
    : _settings = DriftPlaybackSettingsRepository(_db, clock: clock);

  static const key = SyncedSettings.lastStation;

  final AppDatabase _db;
  final DriftPlaybackSettingsRepository _settings;

  Future<String?> _text() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  @override
  Future<LastStation?> read() async {
    final text = await _text();
    return text == null ? null : decodeStoredLastStation(text)?.station;
  }

  @override
  Stream<void> get changes =>
      (_db.select(_db.settings)..where((s) => s.key.equals(key)))
          .watchSingleOrNull()
          .map((r) => r?.value)
          .distinct();

  @override
  Future<void> write(LastStation last) =>
      _settings.put(key, jsonEncode(lastStationToJson(last)));

  @override
  Future<void> clear() async {
    // Written every time, whatever is stored here: the clear must beat a
    // station another device recorded earlier and this one has not pulled,
    // and an older stored clear would lose to it.
    await _settings.put(key, _noStation);
  }
}

const _noStation = 'null';

/// The wire form of the `last_station` setting for [last] (the station
/// fields of a favourite, snake_case, plus `played_at`).
Map<String, Object?> lastStationToJson(LastStation last) {
  final s = FavouriteStation.of(last.station);
  return {
    'id': s.id,
    'name': s.name,
    'stream_url': s.streamUrl,
    'favicon': s.favicon,
    'country_code': s.countryCode,
    'languages': s.languages,
    'hls': s.hls,
    'played_at': last.playedAt.millisecondsSinceEpoch,
  };
}

/// The station in [json] (a decoded `last_station` value); null for anything
/// that is not a valid snapshot (a wrong type, a value a favourite would not
/// accept).
LastStation? lastStationFromJson(Object? json) {
  try {
    if (json is! Map<String, Object?>) return null;
    final languages = json['languages'];
    final playedAt = json['played_at'];
    if (languages is! List ||
        playedAt is! int ||
        playedAt < 0 ||
        playedAt > maxFavouritePosition) {
      return null;
    }
    final snapshot = FavouriteStation(
      id: json['id'] as String,
      name: json['name'] as String,
      streamUrl: json['stream_url'] as String,
      favicon: json['favicon'] as String?,
      countryCode: json['country_code'] as String?,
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

/// What the row text [text] holds: `(station: null)` for the recorded clear,
/// the station for a valid snapshot, and null (nothing usable) for anything
/// else.
({LastStation? station})? decodeStoredLastStation(String text) {
  try {
    final json = jsonDecode(text);
    if (json == null) return (station: null);
    final station = lastStationFromJson(json);
    return station == null ? null : (station: station);
  } on Object {
    return null;
  }
}

/// The row text to store for a `last_station` value pulled from the server
/// (null for a clear, else the station); null when the value is not valid.
String? storedLastStation(Object? value) {
  if (value == null) return _noStation;
  final station = lastStationFromJson(value);
  return station == null ? null : jsonEncode(lastStationToJson(station));
}
