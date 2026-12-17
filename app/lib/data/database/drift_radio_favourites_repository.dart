import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/radio_favourites.dart';
import 'app_database.dart';
import 'sync_keys.dart';

export '../../domain/radio_favourites.dart';

/// [RadioFavouritesRepository] on the `radio_favourites` table (live radio,
/// D52). Synced: every write stamps the row (corrected clock, this
/// installation) and records it in the sync outbox, in the same transaction.
/// Rows are never deleted: removing sets the `removed` tombstone.
class DriftRadioFavouritesRepository implements RadioFavouritesRepository {
  DriftRadioFavouritesRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// The station of a row; null when its languages cannot be read (this build
  /// never writes such a row).
  static FavouriteStation? fromRow(RadioFavouriteRow row) {
    final languages = decodeLanguages(row.languages);
    if (languages == null) return null;
    return FavouriteStation(
      id: row.stationId,
      name: row.name,
      streamUrl: row.streamUrl,
      favicon: row.favicon,
      countryCode: row.countryCode,
      languages: languages,
      hls: row.hls,
      position: row.position,
    );
  }

  /// The languages column is a JSON list of strings.
  static String encodeLanguages(List<String> languages) =>
      jsonEncode(languages);

  /// The list of a languages column, null when it is not a JSON list of
  /// strings.
  static List<String>? decodeLanguages(String stored) {
    try {
      final decoded = jsonDecode(stored);
      if (decoded is List && decoded.every((e) => e is String)) {
        return List<String>.unmodifiable(decoded.cast<String>());
      }
    } on FormatException {
      // Not JSON.
    }
    return null;
  }

  static int _inOrder(FavouriteStation a, FavouriteStation b) {
    final byPosition = a.position.compareTo(b.position);
    return byPosition != 0 ? byPosition : a.id.compareTo(b.id);
  }

  static List<FavouriteStation> _live(List<RadioFavouriteRow> rows) => [
    for (final row in rows)
      if (!row.removed) ?fromRow(row),
  ]..sort(_inOrder);

  SimpleSelectStatement<$RadioFavouritesTable, RadioFavouriteRow>
  _liveQuery() =>
      _db.select(_db.radioFavourites)..where((f) => f.removed.equals(false));

  @override
  Stream<List<FavouriteStation>> watchAll() => _liveQuery().watch().map(
    (rows) => List<FavouriteStation>.unmodifiable(_live(rows)),
  );

  @override
  Stream<Set<String>> watchIds() => _liveQuery().watch().map(
    (rows) => Set<String>.unmodifiable({for (final r in rows) r.stationId}),
  );

  @override
  Future<void> add(FavouriteStation station) async {
    // Validated as given, before a position is chosen.
    final given = station.copyWith(position: 0).issues;
    if (given.isNotEmpty) throw InvalidFavouriteException(given);
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final rows = await _db.select(_db.radioFavourites).get();
      final existing = rows.where((r) => r.stationId == station.id).firstOrNull;
      if (existing != null && !existing.removed) return;
      final last = _live(rows)
          .fold<int>(-1, (m, f) => f.position > m ? f.position : m);
      final position = last >= maxFavouritePosition
          ? maxFavouritePosition
          : last + 1;
      final at = await _db.allocateStamp(_clock(), after: existing?.updatedAt);
      await _db
          .into(_db.radioFavourites)
          .insertOnConflictUpdate(
            RadioFavouritesCompanion.insert(
              stationId: station.id,
              name: station.name,
              streamUrl: station.streamUrl,
              favicon: Value(station.favicon),
              countryCode: Value(station.countryCode),
              languages: Value(encodeLanguages(station.languages)),
              hls: Value(station.hls),
              position: position,
              removed: const Value(false),
              updatedAt: at,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.radioFavourite, station.id);
    });
  }

  @override
  Future<void> remove(String id) async {
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row =
          await (_db.select(
                _db.radioFavourites,
              )..where((f) => f.stationId.equals(id) & f.removed.equals(false)))
              .getSingleOrNull();
      if (row == null) return;
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(
        _db.radioFavourites,
      )..where((f) => f.stationId.equals(id))).write(
        RadioFavouritesCompanion(
          removed: const Value(true),
          updatedAt: Value(at),
          deviceId: Value(deviceId),
        ),
      );
      await _db.enqueueSync(SyncKind.radioFavourite, id);
    });
  }

  @override
  Future<void> move(String id, int toIndex) async {
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final rows = await _db.select(_db.radioFavourites).get();
      final order = _live(rows);
      final from = order.indexWhere((f) => f.id == id);
      if (from < 0) return;
      final to = toIndex.clamp(0, order.length - 1);
      if (to == from) return;
      final moved = order.removeAt(from);
      order.insert(to, moved);
      final stamps = {for (final r in rows) r.stationId: r.updatedAt};
      for (final (i, station) in order.indexed) {
        if (station.position == i) continue;
        final at = await _db.allocateStamp(_clock(), after: stamps[station.id]);
        await (_db.update(
          _db.radioFavourites,
        )..where((f) => f.stationId.equals(station.id))).write(
          RadioFavouritesCompanion(
            position: Value(i),
            updatedAt: Value(at),
            deviceId: Value(deviceId),
          ),
        );
        await _db.enqueueSync(SyncKind.radioFavourite, station.id);
      }
    });
  }
}
