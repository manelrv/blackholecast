import '../../domain/transcription_model.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart' show LocalSettings;

/// [TranscriptionModelPreferences] in the local `settings` table under
/// [LocalSettings.transcriptionModel]: device only, never synced, no outbox
/// row.
class SettingsTranscriptionModelPreferences
    implements TranscriptionModelPreferences {
  SettingsTranscriptionModelPreferences(this._db);

  final AppDatabase _db;

  @override
  Stream<TranscriptionModelId> watchDefault() {
    final query = _db.select(_db.settings)
      ..where((s) => s.key.equals(LocalSettings.transcriptionModel));
    return query.watchSingleOrNull().map((row) {
      final name = row?.value;
      return TranscriptionModelId.values.firstWhere(
        (id) => id.name == name,
        orElse: () => TranscriptionModelId.standard,
      );
    }).distinct();
  }

  @override
  Future<void> setDefault(TranscriptionModelId id) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LocalSettings.transcriptionModel,
          value: id.name,
        ),
      );
}
