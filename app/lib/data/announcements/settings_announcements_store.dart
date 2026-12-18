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
  Future<Map<String, DateTime>> readDismissed() async {
    final json = await _read(LocalSettings.announcementsDismissed);
    final ids = <String, DateTime>{};
    if (json is! List) return ids;
    for (final item in json) {
      try {
        final map = item as Map<String, Object?>;
        ids[map['id']! as String] = DateTime.parse(map['endsAt']! as String);
      } on Object {
        // One bad entry never hides the others.
      }
    }
    return ids;
  }

  @override
  Future<void> writeDismissed(Map<String, DateTime> ids) =>
      _write(LocalSettings.announcementsDismissed, [
        for (final id in ids.keys.toList()..sort())
          {'id': id, 'endsAt': ids[id]!.toUtc().toIso8601String()},
      ]);
}
