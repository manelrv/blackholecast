import 'dart:convert';

import '../../domain/announcements.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart';

/// The last good list and the closed ids in the device's `settings` table
/// ([LocalSettings.announcementsCache], [LocalSettings.announcementsDismissed]):
/// never synced, no schema change. Unreadable values read as empty.
class SettingsAnnouncementsStore implements AnnouncementsStore {
  SettingsAnnouncementsStore(this._db);

  final AppDatabase _db;

  Future<Object?> _read(String key) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    if (row == null) return null;
    try {
      return jsonDecode(row.value);
    } on FormatException {
      return null;
    }
  }

  Future<void> _write(String key, Object value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: key, value: jsonEncode(value)),
      );

  @override
  Future<List<AppAnnouncement>> readList() async {
    final json = await _read(LocalSettings.announcementsCache);
    if (json is! List) return const [];
    final list = <AppAnnouncement>[];
    for (final item in json) {
      try {
        list.add(AppAnnouncement.fromJson(item as Map<String, Object?>));
      } on Object {
        // One bad entry never hides the others.
      }
    }
    return list;
  }

  @override
  Future<void> writeList(List<AppAnnouncement> list) => _write(
    LocalSettings.announcementsCache,
    [for (final a in list) a.toJson()],
  );

  @override
  Future<Set<String>> readDismissed() async {
    final json = await _read(LocalSettings.announcementsDismissed);
    return json is List ? {...json.whereType<String>()} : {};
  }

  @override
  Future<void> writeDismissed(Set<String> ids) =>
      _write(LocalSettings.announcementsDismissed, ids.toList()..sort());
}
