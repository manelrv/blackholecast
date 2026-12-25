import '../database/app_database.dart';

/// What the Library shows (S4.1 of `odd/tasks/live-radio.md`): the
/// subscriptions, the radio stations or the listening history (I25).
enum LibrarySection { podcasts, radio, history }

/// The section named [value] (`podcasts`, `radio`, `history`); null for
/// anything else, so a value a newer or older version wrote reads as "none
/// saved" (the Library then opens on Podcasts).
LibrarySection? parseLibrarySection(String? value) {
  for (final section in LibrarySection.values) {
    if (section.name == value) return section;
  }
  return null;
}

/// Where the last Library section is kept (device only).
abstract interface class LibrarySectionStore {
  /// The saved section; null when none was saved (or the stored value is not
  /// a section).
  Future<LibrarySection?> read();

  Future<void> write(LibrarySection section);
}

/// The `settings` table row [key]: a device preference, never synced (it is
/// not in `SyncedSettings.keys`), no schema change.
class SettingsLibrarySectionStore implements LibrarySectionStore {
  SettingsLibrarySectionStore(this._db);

  static const key = 'library_section';

  final AppDatabase _db;

  @override
  Future<LibrarySection?> read() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return parseLibrarySection(row?.value);
  }

  @override
  Future<void> write(LibrarySection section) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: key, value: section.name),
      );
}
