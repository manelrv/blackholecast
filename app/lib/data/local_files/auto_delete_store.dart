import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../../domain/my_files_auto_delete.dart';
import '../../domain/my_files_auto_delete_service.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart';

T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}

Map<Object?, Object?>? _object(String? text) {
  if (text == null) return null;
  try {
    final json = jsonDecode(text);
    return json is Map ? json : null;
  } on FormatException {
    return null;
  }
}

/// The settings as the text stored in their row.
String encodeAutoDeleteSettings(AutoDeleteSettings settings) => jsonEncode({
  'played': settings.played.name,
  'unplayed': settings.unplayed.name,
});

/// The settings stored as [text]; anything unreadable or unknown reads as
/// Never, per part (the safe value: nothing is deleted).
AutoDeleteSettings decodeAutoDeleteSettings(String? text) {
  final json = _object(text);
  if (json == null) return const AutoDeleteSettings();
  return AutoDeleteSettings(
    played:
        _byName(PlayedFilesRule.values, json['played']) ??
        PlayedFilesRule.never,
    unplayed:
        _byName(UnplayedFilesRule.values, json['unplayed']) ??
        UnplayedFilesRule.never,
  );
}

/// The marks as the text stored in their row: UTC microseconds per file id
/// (full precision, so a stored time never falls before the one it records).
String encodeAutoDeleteMarks(AutoDeleteMarks marks) => jsonEncode({
  'warned': {
    for (final e in marks.warned.entries)
      e.key: e.value.toUtc().microsecondsSinceEpoch,
  },
  'kept': marks.kept.toList()..sort(),
});

/// The marks stored as [text]. Nothing stored is no marks. A row that cannot
/// be read as a whole (not an object, `warned` not an object, `kept` not a list
/// of text) is [AutoDeleteMarks.corrupt]: it may hold Keeps, so the deletion
/// fails closed instead of reading it as empty. A single `warned` entry that is
/// not a number is dropped: a lost warning only restarts that file's window.
AutoDeleteMarks decodeAutoDeleteMarks(String? text) {
  if (text == null) return const AutoDeleteMarks();
  final json = _object(text);
  if (json == null) return const AutoDeleteMarks.corrupt();
  final warned = <String, DateTime>{};
  final stored = json['warned'];
  if (stored != null) {
    if (stored is! Map) return const AutoDeleteMarks.corrupt();
    for (final entry in stored.entries) {
      final id = entry.key;
      final micros = entry.value;
      if (id is String && micros is int) {
        warned[id] = DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
      }
    }
  }
  final kept = json['kept'];
  if (kept != null && (kept is! List || kept.any((k) => k is! String))) {
    return const AutoDeleteMarks.corrupt();
  }
  return AutoDeleteMarks(
    warned: warned,
    kept: kept == null ? const {} : {...(kept as List).cast<String>()},
  );
}

/// The `settings` rows [LocalSettings.myFilesAutoDelete] (the two settings)
/// and [LocalSettings.myFilesAutoDeleteMarks] (the marks): never synced or
/// exported (neither is in `SyncedSettings.keys`), no schema change.
class SettingsAutoDeleteStore implements AutoDeleteStore {
  SettingsAutoDeleteStore(this._db);

  final AppDatabase _db;

  Stream<String?> _watch(String row) => (_db.select(
    _db.settings,
  )..where((s) => s.key.equals(row))).watchSingleOrNull().map((r) => r?.value);

  Future<String?> _read(String row) async => (await (_db.select(
    _db.settings,
  )..where((s) => s.key.equals(row))).getSingleOrNull())?.value;

  Future<void> _write(String row, String text) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion(key: Value(row), value: Value(text)),
      );

  @override
  Stream<AutoDeleteSettings> watchSettings() =>
      _watch(LocalSettings.myFilesAutoDelete)
          .map(decodeAutoDeleteSettings)
          .distinct();

  @override
  Future<AutoDeleteSettings> readSettings() async =>
      decodeAutoDeleteSettings(await _read(LocalSettings.myFilesAutoDelete));

  @override
  Future<void> writeSettings(AutoDeleteSettings settings) => _write(
    LocalSettings.myFilesAutoDelete,
    encodeAutoDeleteSettings(settings),
  );

  @override
  Stream<AutoDeleteMarks> watchMarks() =>
      _watch(LocalSettings.myFilesAutoDeleteMarks)
          .map(decodeAutoDeleteMarks)
          .distinct();

  @override
  Future<AutoDeleteMarks> readMarks() async =>
      decodeAutoDeleteMarks(await _read(LocalSettings.myFilesAutoDeleteMarks));

  @override
  Future<void> updateMarks(
    AutoDeleteMarks Function(AutoDeleteMarks current) change,
  ) => _db.transaction(() async {
    final current = decodeAutoDeleteMarks(
      await _read(LocalSettings.myFilesAutoDeleteMarks),
    );
    // Never replace what cannot be read: it may hold Keeps.
    if (current.corrupt) return;
    final next = change(current);
    if (next == current) return;
    await _write(
      LocalSettings.myFilesAutoDeleteMarks,
      encodeAutoDeleteMarks(next),
    );
  });
}
