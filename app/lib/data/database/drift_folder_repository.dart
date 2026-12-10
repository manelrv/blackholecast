import 'package:drift/drift.dart';

import '../../domain/folder.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'app_database.dart';
import 'sync_keys.dart';

export '../../domain/folder.dart';

/// [FolderRepository] on the `folders` and `podcast_folders` tables (D24).
/// Synced: every write stamps the row (corrected clock, this installation) and
/// records it in the sync outbox, in the same transaction. Folder rows are
/// never deleted: deleting sets the `removed` tombstone. Membership rows are
/// never deleted either: taking a podcast out writes a null folder.
class DriftFolderRepository implements FolderRepository {
  DriftFolderRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// The folder of a row; null when its colour or icon cannot be read (the
  /// API never writes such a row).
  static Folder? fromRow(FolderRow row) {
    final colour = SmartListColour.fromToken(row.colour);
    final icon = FolderIcon.fromToken(row.icon);
    if (colour == null || icon == null) return null;
    return Folder(
      id: row.id,
      name: row.name,
      colour: colour,
      icon: icon,
      position: row.position,
      removed: row.removed,
    );
  }

  static int _inOrder(Folder a, Folder b) {
    final byPosition = a.position.compareTo(b.position);
    if (byPosition != 0) return byPosition;
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.id.compareTo(b.id);
  }

  Future<List<Folder>> _live() async => [
    for (final row in await (_db.select(
      _db.folders,
    )..where((f) => f.removed.equals(false))).get())
      ?fromRow(row),
  ]..sort(_inOrder);

  @override
  Stream<List<Folder>> watchAll() {
    final query = _db.select(_db.folders)
      ..where((f) => f.removed.equals(false));
    return query.watch().map((rows) {
      final folders = [for (final row in rows) ?fromRow(row)]..sort(_inOrder);
      return List<Folder>.unmodifiable(folders);
    });
  }

  @override
  Future<Folder?> get(String id) async {
    final row =
        await (_db.select(_db.folders)
              ..where((f) => f.id.equals(id) & f.removed.equals(false)))
            .getSingleOrNull();
    return row == null ? null : fromRow(row);
  }

  /// Memberships in a folder that exists, as a join (a membership naming an
  /// unknown or deleted folder has no row here: it reads as loose).
  static JoinedSelectStatement<HasResultSet, dynamic> _membershipQuery(
    AppDatabase db,
  ) => db.select(db.podcastFolders).join([
    innerJoin(
      db.folders,
      db.folders.id.equalsExp(db.podcastFolders.folderId) &
          db.folders.removed.equals(false),
    ),
  ]);

  static Map<String, String> _membershipMap(
    AppDatabase db,
    List<TypedResult> rows,
  ) => Map<String, String>.unmodifiable({
    for (final r in rows)
      r.readTable(db.podcastFolders).feedUrl: r
          .readTable(db.podcastFolders)
          .folderId!,
  });

  /// The folder of each podcast read once from [db] (what [watchMemberships]
  /// emits), for code that has no repository (the smart list automation).
  static Future<Map<String, String>> loadMemberships(AppDatabase db) async =>
      _membershipMap(db, await _membershipQuery(db).get());

  @override
  Stream<Map<String, String>> watchMemberships() =>
      _membershipQuery(_db).watch().map((rows) => _membershipMap(_db, rows));

  /// [folder] as stored: trimmed name. The input is validated as given first
  /// (nothing is repaired); throws when it, or the trimmed result, is not
  /// valid.
  static Folder _checked(Folder folder) {
    final given = folder.issues;
    if (given.isNotEmpty) throw InvalidFolderException(given);
    final clean = folder.copyWith(name: folder.name.trim());
    final issues = clean.issues;
    if (issues.isNotEmpty) throw InvalidFolderException(issues);
    return clean;
  }

  @override
  Future<Folder> create({
    required String name,
    required SmartListColour colour,
    required FolderIcon icon,
  }) async {
    // Validated as given, before a position is chosen.
    final id = newFolderId();
    _checked(
      Folder(id: id, name: name, colour: colour, icon: icon, position: 0),
    );
    final deviceId = await _db.deviceId();
    return _db.transaction(() async {
      final last = (await _live()).fold<int>(
        -1,
        (m, f) => f.position > m ? f.position : m,
      );
      final folder = _checked(
        Folder(
          id: id,
          name: name,
          colour: colour,
          icon: icon,
          position: last >= maxFolderPosition ? maxFolderPosition : last + 1,
        ),
      );
      final at = await _db.allocateStamp(_clock());
      await _db
          .into(_db.folders)
          .insert(
            FoldersCompanion.insert(
              id: folder.id,
              name: folder.name,
              colour: folder.colour.name,
              icon: folder.icon.name,
              position: folder.position,
              updatedAt: at,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.folder, folder.id);
      return folder;
    });
  }

  @override
  Future<void> update(Folder folder) async {
    final clean = _checked(folder);
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row = await (_db.select(
        _db.folders,
      )..where((f) => f.id.equals(clean.id))).getSingleOrNull();
      if (row == null || row.removed) return;
      final stored = fromRow(row);
      if (stored != null &&
          stored.name == clean.name &&
          stored.colour == clean.colour &&
          stored.icon == clean.icon) {
        return;
      }
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(
        _db.folders,
      )..where((f) => f.id.equals(clean.id))).write(
        FoldersCompanion(
          name: Value(clean.name),
          colour: Value(clean.colour.name),
          icon: Value(clean.icon.name),
          updatedAt: Value(at),
          deviceId: Value(deviceId),
        ),
      );
      await _db.enqueueSync(SyncKind.folder, clean.id);
    });
  }

  @override
  Future<void> move(String id, int delta) async {
    if (delta == 0) return;
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final order = await _live();
      final from = order.indexWhere((f) => f.id == id);
      final to = from + delta;
      if (from < 0 || to < 0 || to >= order.length) return;
      final moved = order.removeAt(from);
      order.insert(to, moved);
      final stamps = {
        for (final r in await _db.select(_db.folders).get()) r.id: r.updatedAt,
      };
      for (final (i, folder) in order.indexed) {
        if (folder.position == i) continue;
        final at = await _db.allocateStamp(_clock(), after: stamps[folder.id]);
        await (_db.update(
          _db.folders,
        )..where((f) => f.id.equals(folder.id))).write(
          FoldersCompanion(
            position: Value(i),
            updatedAt: Value(at),
            deviceId: Value(deviceId),
          ),
        );
        await _db.enqueueSync(SyncKind.folder, folder.id);
      }
    });
  }

  @override
  Future<void> delete(String id) async {
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row =
          await (_db.select(_db.folders)
                ..where((f) => f.id.equals(id) & f.removed.equals(false)))
              .getSingleOrNull();
      if (row == null) return;
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(_db.folders)..where((f) => f.id.equals(id))).write(
        FoldersCompanion(
          removed: const Value(true),
          updatedAt: Value(at),
          deviceId: Value(deviceId),
        ),
      );
      await _db.enqueueSync(SyncKind.folder, id);
      final members = await (_db.select(
        _db.podcastFolders,
      )..where((m) => m.folderId.equals(id))).get();
      for (final m in members) {
        final stamp = await _db.allocateStamp(_clock(), after: m.updatedAt);
        await (_db.update(
          _db.podcastFolders,
        )..where((r) => r.feedUrl.equals(m.feedUrl))).write(
          PodcastFoldersCompanion(
            folderId: const Value(null),
            updatedAt: Value(stamp),
            deviceId: Value(deviceId),
          ),
        );
        await _db.enqueueSync(SyncKind.podcastFolder, m.feedUrl);
      }
    });
  }

  @override
  Future<void> setFolder(Uri feedUrl, String? folderId) async {
    final issues = <FolderIssue>{
      // As given: userinfo or a scheme the server refuses is not repaired by
      // normalizing it away.
      if (!isSyncableMembershipUrl(feedUrl.toString())) FolderIssue.feedUrl,
      if (folderId != null && !isCanonicalUuid(folderId)) FolderIssue.id,
    };
    if (issues.isNotEmpty) throw InvalidFolderException(issues);
    final key = normalizeFeedUrl(feedUrl).toString();
    if (!isSyncableMembershipUrl(key)) {
      throw const InvalidFolderException({FolderIssue.feedUrl});
    }
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      if (folderId != null && await get(folderId) == null) {
        throw const InvalidFolderException({FolderIssue.unknownFolder});
      }
      final row = await (_db.select(
        _db.podcastFolders,
      )..where((m) => m.feedUrl.equals(key))).getSingleOrNull();
      if (row?.folderId == folderId) return;
      final at = await _db.allocateStamp(_clock(), after: row?.updatedAt);
      await _db
          .into(_db.podcastFolders)
          .insertOnConflictUpdate(
            PodcastFoldersCompanion.insert(
              feedUrl: key,
              folderId: Value(folderId),
              updatedAt: at,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.podcastFolder, key);
    });
  }
}
