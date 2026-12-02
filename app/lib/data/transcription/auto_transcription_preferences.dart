import '../../domain/auto_transcription.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart';

/// [AutoTranscriptionPreferences] in the local `settings` table under
/// [LocalSettings.autoTranscription]: the row holds the time it was turned on
/// (UTC milliseconds); no row, or an unreadable one, is off. Never synced.
class SettingsAutoTranscriptionPreferences
    implements AutoTranscriptionPreferences {
  SettingsAutoTranscriptionPreferences(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Stream<AutoTranscriptionSetting> watch() {
    final query = _db.select(_db.settings)
      ..where((s) => s.key.equals(LocalSettings.autoTranscription));
    return query.watchSingleOrNull().map((row) {
      final millis = int.tryParse(row?.value ?? '');
      return AutoTranscriptionSetting(
        enabledAt: millis == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
      );
    }).distinct();
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    if (!enabled) {
      await (_db.delete(
        _db.settings,
      )..where((s) => s.key.equals(LocalSettings.autoTranscription))).go();
      return;
    }
    if ((await watch().first).enabled) return;
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: LocalSettings.autoTranscription,
            value: '${_clock().toUtc().millisecondsSinceEpoch}',
          ),
        );
  }
}
