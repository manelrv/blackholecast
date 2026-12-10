import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/smart_list.dart';
import 'app_database.dart';
import 'sync_keys.dart';

export '../../domain/smart_list.dart';

/// [SmartListRepository] on the `smart_lists` table (S2, S3). Synced (S18):
/// every write stamps the row (corrected clock, this installation) and records
/// it in the sync outbox, in the same transaction. Rows are never deleted:
/// deleting sets the `removed` tombstone, which keeps the full definition.
class DriftSmartListRepository implements SmartListRepository {
  DriftSmartListRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// The list of a row; null when its colour or definition cannot be read
  /// (the API never writes such a row).
  static SmartList? fromRow(SmartListRow row) {
    final colour = SmartListColour.fromToken(row.colour);
    Object? json;
    try {
      json = jsonDecode(row.definitionJson);
    } on FormatException {
      return null;
    }
    final definition = SmartListDefinition.fromJson(json);
    if (colour == null || definition == null) return null;
    return SmartList(
      id: row.id,
      name: row.name,
      colour: colour,
      definition: definition,
      removed: row.removed,
    );
  }

  @override
  Stream<List<SmartList>> watchAll() {
    final query = _db.select(_db.smartLists)
      ..where((l) => l.removed.equals(false));
    return query.watch().map((rows) {
      final lists = [for (final row in rows) ?fromRow(row)]..sort(_byName);
      return List<SmartList>.unmodifiable(lists);
    });
  }

  static int _byName(SmartList a, SmartList b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.id.compareTo(b.id);
  }

  @override
  Future<SmartList?> get(String id) async {
    final row =
        await (_db.select(_db.smartLists)
              ..where((l) => l.id.equals(id) & l.removed.equals(false)))
            .getSingleOrNull();
    return row == null ? null : fromRow(row);
  }

  /// [list] as stored: trimmed name, normalized definition. The input is
  /// validated as given first (nothing is repaired); throws when it, or the
  /// normalized result, is not valid.
  static SmartList _checked(SmartList list) {
    final given = list.issues;
    if (given.isNotEmpty) throw InvalidSmartListException(given);
    final clean = list.copyWith(
      name: list.name.trim(),
      definition: list.definition.normalized(),
    );
    final issues = clean.issues;
    if (issues.isNotEmpty) throw InvalidSmartListException(issues);
    return clean;
  }

  @override
  Future<SmartList> create({
    required String name,
    required SmartListColour colour,
    required SmartListDefinition definition,
  }) async {
    final list = _checked(
      SmartList(
        id: newSmartListId(),
        name: name,
        colour: colour,
        definition: definition,
      ),
    );
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final at = await _db.allocateStamp(_clock());
      await _db
          .into(_db.smartLists)
          .insert(
            SmartListsCompanion.insert(
              id: list.id,
              name: list.name,
              colour: list.colour.name,
              definitionJson: jsonEncode(list.definition.toJson()),
              updatedAt: at,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.smartList, list.id);
    });
    return list;
  }

  @override
  Future<void> update(SmartList list) async {
    final clean = _checked(list);
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row = await (_db.select(
        _db.smartLists,
      )..where((l) => l.id.equals(clean.id))).getSingleOrNull();
      if (row == null || row.removed) return;
      if (fromRow(row) == clean.copyWith(removed: false)) return;
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(
        _db.smartLists,
      )..where((l) => l.id.equals(clean.id))).write(
        SmartListsCompanion(
          name: Value(clean.name),
          colour: Value(clean.colour.name),
          definitionJson: Value(jsonEncode(clean.definition.toJson())),
          updatedAt: Value(at),
          deviceId: Value(deviceId),
        ),
      );
      await _db.enqueueSync(SyncKind.smartList, clean.id);
    });
  }

  @override
  Future<void> delete(String id) async {
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row =
          await (_db.select(_db.smartLists)
                ..where((l) => l.id.equals(id) & l.removed.equals(false)))
              .getSingleOrNull();
      if (row == null) return;
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(_db.smartLists)..where((l) => l.id.equals(id))).write(
        SmartListsCompanion(
          removed: const Value(true),
          updatedAt: Value(at),
          deviceId: Value(deviceId),
        ),
      );
      await _db.enqueueSync(SyncKind.smartList, id);
    });
  }
}
