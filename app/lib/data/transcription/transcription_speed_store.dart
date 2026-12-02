import '../../domain/transcription_model.dart';
import '../../domain/transcription_speed.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart' show LocalSettings;

/// [TranscriptionSpeedStore] in the local `settings` table, one row per model
/// under [LocalSettings.transcriptionSpeedPrefix]: device only, never synced,
/// no outbox row.
class SettingsTranscriptionSpeedStore implements TranscriptionSpeedStore {
  SettingsTranscriptionSpeedStore(this._db);

  final AppDatabase _db;

  static String _keyOf(TranscriptionModelId id) =>
      '${LocalSettings.transcriptionSpeedPrefix}${id.name}';

  static double? _parse(String? value) {
    final factor = value == null ? null : double.tryParse(value);
    return factor != null && factor.isFinite && factor > 0 ? factor : null;
  }

  @override
  Stream<Map<TranscriptionModelId, double>> watch() {
    final query = _db.select(_db.settings)
      ..where(
        (s) => s.key.isIn([
          for (final id in TranscriptionModelId.values) _keyOf(id),
        ]),
      );
    return query
        .watch()
        .map((rows) {
          final byKey = {for (final r in rows) r.key: r.value};
          return {
            for (final id in TranscriptionModelId.values)
              id: ?_parse(byKey[_keyOf(id)]),
          };
        })
        .distinct(_sameFactors);
  }

  static bool _sameFactors(
    Map<TranscriptionModelId, double> a,
    Map<TranscriptionModelId, double> b,
  ) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  @override
  Future<double?> factorOf(TranscriptionModelId id) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_keyOf(id)))).getSingleOrNull();
    return _parse(row?.value);
  }

  @override
  Future<double> record(TranscriptionModelId id, double sample) async {
    final previous = await factorOf(id);
    if (!sample.isFinite || sample <= 0) return previous ?? sample;
    final next = blendSpeedFactor(previous, sample);
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: _keyOf(id), value: '$next'),
        );
    return next;
  }
}
