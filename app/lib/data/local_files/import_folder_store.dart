import '../database/app_database.dart';
import '../database/sync_keys.dart';

/// Where the folder of the last file added to My files is kept (device only),
/// so the desktop picker opens there next time (I42, S17).
abstract interface class ImportFolderStore {
  /// The saved folder; null when none was saved.
  Future<String?> read();

  Future<void> write(String folder);
}

/// The `settings` row [LocalSettings.myFilesImportFolder]: never synced or
/// exported (it is not in `SyncedSettings.keys`), no schema change.
class SettingsImportFolderStore implements ImportFolderStore {
  SettingsImportFolderStore(this._db);

  final AppDatabase _db;

  @override
  Future<String?> read() async {
    final row =
        await (_db.select(_db.settings)
              ..where((s) => s.key.equals(LocalSettings.myFilesImportFolder)))
            .getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> write(String folder) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LocalSettings.myFilesImportFolder,
          value: folder,
        ),
      );
}
