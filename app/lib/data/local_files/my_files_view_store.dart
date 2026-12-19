import 'dart:convert';

import '../../domain/my_files_view.dart';
import '../database/app_database.dart';
import '../database/sync_keys.dart';

/// Where the My files order, grouping and open groups are kept (device only).
abstract interface class MyFilesViewStore {
  /// The saved choice; the defaults when none was saved or it is unreadable.
  Future<MyFilesView> read();

  Future<void> write(MyFilesView view);
}

T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}

/// The view as the text stored in the settings row.
String encodeMyFilesView(MyFilesView view) => jsonEncode({
  'sort': view.sort.name,
  'group': view.group.name,
  'expanded': {
    for (final e in view.expanded.entries)
      if (e.value.isNotEmpty) e.key.name: e.value.toList()..sort(),
  },
});

/// The view stored as [text]; anything unreadable reads as the defaults, and
/// so does each part that is not understood.
MyFilesView decodeMyFilesView(String? text) {
  if (text == null) return const MyFilesView();
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return const MyFilesView();
  }
  if (json is! Map) return const MyFilesView();
  final expanded = <LocalFileGroupBy, Set<String>>{};
  final stored = json['expanded'];
  if (stored is Map) {
    for (final e in stored.entries) {
      final mode = _byName(LocalFileGroupBy.values, e.key);
      if (mode == null || mode == LocalFileGroupBy.none) continue;
      final keys = e.value;
      if (keys is List) expanded[mode] = {...keys.whereType<String>()};
    }
  }
  return MyFilesView(
    sort: _byName(LocalFileSort.values, json['sort']) ?? LocalFileSort.recent,
    group:
        _byName(LocalFileGroupBy.values, json['group']) ??
        LocalFileGroupBy.none,
    expanded: expanded,
  );
}

/// The `settings` row [LocalSettings.myFilesView]: never synced (it is not in
/// `SyncedSettings.keys`), no schema change.
class SettingsMyFilesViewStore implements MyFilesViewStore {
  SettingsMyFilesViewStore(this._db);

  final AppDatabase _db;

  @override
  Future<MyFilesView> read() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(LocalSettings.myFilesView))).getSingleOrNull();
    return decodeMyFilesView(row?.value);
  }

  @override
  Future<void> write(MyFilesView view) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LocalSettings.myFilesView,
          value: encodeMyFilesView(view),
        ),
      );
}
