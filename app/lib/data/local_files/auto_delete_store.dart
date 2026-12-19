import 'dart:convert';

import 'package:drift/drift.dart' show SimpleSelectStatement, Value;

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
AutoDeleteMarks decodeAutoDeleteMarks(String? text, {bool settingsOn = false}) {
  // No row while a setting is on: the Keeps may be what is missing.
  if (text == null) {
    return settingsOn
        ? const AutoDeleteMarks.corrupt()
        : const AutoDeleteMarks();
  }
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
  // `kept` is always written; absent or null means the row lost its Keeps.
  final kept = json['kept'];
  if (kept is! List || kept.any((k) => k is! String)) {
    return const AutoDeleteMarks.corrupt();
  }
  return AutoDeleteMarks(warned: warned, kept: {...kept.cast<String>()});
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

  /// Writes the marks row together with the sentinel that it has existed.
  Future<void> _writeMarks(AutoDeleteMarks marks) async {
    await _write(
      LocalSettings.myFilesAutoDeleteMarks,
      encodeAutoDeleteMarks(marks),
    );
    await _write(LocalSettings.myFilesAutoDeleteMarksExisted, '1');
  }

  /// Turning a setting on writes the first clean marks row in the same step,
  /// and only the first: once the sentinel says a row has existed, a missing
  /// row (or a corrupt one) is lost Keeps and stays paused until Reset, however
  /// the settings change.
  @override
  Future<void> writeSettings(AutoDeleteSettings settings) =>
      _db.transaction(() async {
        await _write(
          LocalSettings.myFilesAutoDelete,
          encodeAutoDeleteSettings(settings),
        );
        if (settings.isOn &&
            await _read(LocalSettings.myFilesAutoDeleteMarks) == null &&
            await _read(LocalSettings.myFilesAutoDeleteMarksExisted) == null) {
          await _writeMarks(const AutoDeleteMarks());
        }
      });

  AutoDeleteMarks _marksOf(List<SettingRow> rows) {
    String? valueOf(String name) {
      for (final row in rows) {
        if (row.key == name) return row.value;
      }
      return null;
    }

    return decodeAutoDeleteMarks(
      valueOf(LocalSettings.myFilesAutoDeleteMarks),
      // No row is only "never set up" while both are off and no row ever was.
      settingsOn:
          decodeAutoDeleteSettings(valueOf(LocalSettings.myFilesAutoDelete))
              .isOn ||
          valueOf(LocalSettings.myFilesAutoDeleteMarksExisted) != null,
    );
  }

  SimpleSelectStatement<$SettingsTable, SettingRow> get _bothRows =>
      _db.select(_db.settings)..where(
        (s) => s.key.isIn([
          LocalSettings.myFilesAutoDelete,
          LocalSettings.myFilesAutoDeleteMarks,
          LocalSettings.myFilesAutoDeleteMarksExisted,
        ]),
      );

  @override
  Stream<AutoDeleteMarks> watchMarks() =>
      _bothRows.watch().map(_marksOf).distinct();

  @override
  Future<AutoDeleteMarks> readMarks() async => _marksOf(await _bothRows.get());

  @override
  Future<void> resetMarks(Set<String> kept) =>
      _db.transaction(() => _writeMarks(AutoDeleteMarks(kept: kept)));

  @override
  Future<void> updateMarks(
    AutoDeleteMarks Function(AutoDeleteMarks current) change,
  ) => _db.transaction(() async {
    final current = _marksOf(await _bothRows.get());
    // Never replace what cannot be read: it may hold Keeps.
    if (current.corrupt) return;
    final next = change(current);
    if (next == current) return;
    await _writeMarks(next);
  });
}
