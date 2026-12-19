import 'dart:convert';

import '../../domain/watched_folder.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart';

/// [WatchedFolderStore] over three `settings` rows
/// ([LocalSettings.watchedFolder], [LocalSettings.watchedFolderImported],
/// [LocalSettings.watchedFolderProblem]): never synced or exported (none is in
/// `SyncedSettings.keys`), no schema change. A value that does not parse reads
/// as nothing stored.
class SettingsWatchedFolderStore implements WatchedFolderStore {
  SettingsWatchedFolderStore(this._db);

  final AppDatabase _db;

  Future<String?> _get(String key) async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _put(String key, String? value) => value == null
      ? (_db.delete(_db.settings)..where((s) => s.key.equals(key))).go()
      : _db
            .into(_db.settings)
            .insertOnConflictUpdate(
              SettingsCompanion.insert(key: key, value: value),
            );

  Object? _json(String? text) {
    if (text == null) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<WatchedFolder?> read() async {
    final json = _json(await _get(LocalSettings.watchedFolder));
    if (json is! Map) return null;
    final uri = json['uri'];
    final name = json['name'];
    if (uri is! String || uri.isEmpty || name is! String) return null;
    return WatchedFolder(uri: uri, name: name);
  }

  @override
  Future<void> write(WatchedFolder? folder) => _put(
    LocalSettings.watchedFolder,
    folder == null
        ? null
        : jsonEncode({'uri': folder.uri, 'name': folder.name}),
  );

  Future<Map<String, Map<String, int>>> _all() async {
    final json = _json(await _get(LocalSettings.watchedFolderImported));
    if (json is! Map) return {};
    return {
      for (final e in json.entries)
        if (e.key is String && e.value is Map)
          e.key as String: {
            for (final d in (e.value as Map).entries)
              if (d.key is String && d.value is int)
                d.key as String: d.value as int,
          },
    };
  }

  @override
  Future<Map<String, int>> imported(String uri) async =>
      (await _all())[uri] ?? {};

  @override
  Future<void> markImported(String uri, Map<String, int> ids) =>
      // Read, merge and write in one transaction: the one path every ledger
      // write takes (the import marker joins the import's own transaction), so
      // concurrent writers never overwrite each other's entries.
      _db.transaction(() async {
        final all = await _all();
        all[uri] = {...?all[uri], ...ids};
        await _put(LocalSettings.watchedFolderImported, jsonEncode(all));
      });

  @override
  Future<WatchedFolderProblem?> readProblem() async {
    final name = await _get(LocalSettings.watchedFolderProblem);
    for (final p in [
      WatchedFolderProblem.revoked,
      WatchedFolderProblem.missing,
    ]) {
      if (p.name == name) return p;
    }
    return null;
  }

  @override
  Future<void> writeProblem(WatchedFolderProblem? problem) =>
      _put(LocalSettings.watchedFolderProblem, problem?.name);
}
