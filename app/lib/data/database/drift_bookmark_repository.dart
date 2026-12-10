import 'package:drift/drift.dart';

import '../../domain/bookmark.dart';
import '../../domain/library_view.dart' show foldForSearch;
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'app_database.dart';
import 'sync_keys.dart';

export '../../domain/bookmark.dart';

/// [BookmarkRepository] on the `bookmarks` table (S4). Synced (S18): every
/// write stamps the row (corrected clock, this installation) and records it in
/// the sync outbox, in the same transaction. Rows are never deleted: deleting
/// sets the `removed` tombstone, which keeps the note and position.
class DriftBookmarkRepository implements BookmarkRepository {
  DriftBookmarkRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  static String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  /// The key of a feed URL given as text, null when it is not a URL at all.
  static String? _keyOf(String feedUrl) {
    final uri = Uri.tryParse(feedUrl);
    return uri == null ? null : _key(uri);
  }

  /// The bookmark of a row.
  static Bookmark fromRow(BookmarkRow row) => Bookmark(
    id: row.id,
    feedUrl: Uri.parse(row.feedUrl),
    guid: row.guid,
    position: Duration(milliseconds: row.positionMs),
    note: row.note,
    createdAt: row.createdAt.toUtc(),
  );

  @override
  Future<Bookmark> add({
    required String feedUrl,
    required String guid,
    required int positionMs,
    String note = '',
  }) async {
    final id = newBookmarkId();
    final feed = _keyOf(feedUrl) ?? feedUrl;
    // The URL as given is checked too: normalizing drops credentials (even an
    // empty `@`), which must be refused, not silently removed.
    final issues = {
      for (final url in {feedUrl, feed})
        ...bookmarkIssues(
          id: id,
          feedUrl: url,
          guid: guid,
          positionMs: positionMs,
          note: note,
        ),
    };
    if (issues.isNotEmpty) throw InvalidBookmarkException(issues);
    final deviceId = await _db.deviceId();
    return _db.transaction(() async {
      final at = await _db.allocateStamp(_clock());
      final row = BookmarkRow(
        id: id,
        feedUrl: feed,
        guid: guid,
        positionMs: positionMs,
        note: note,
        createdAt: at,
        removed: false,
        updatedAt: at,
        deviceId: deviceId,
      );
      await _db.into(_db.bookmarks).insert(row);
      await _db.enqueueSync(SyncKind.bookmark, id);
      return fromRow(row);
    });
  }

  @override
  Future<void> setNote(String id, String note) async {
    if (!isValidBookmarkNote(note)) {
      throw const InvalidBookmarkException({BookmarkIssue.note});
    }
    await _change(id, removedNow: false, (row) {
      if (row.note == note) return null;
      return BookmarksCompanion(note: Value(note));
    });
  }

  @override
  Future<void> delete(String id) => _change(
    id,
    removedNow: false,
    (_) => const BookmarksCompanion(removed: Value(true)),
  );

  @override
  Future<void> restore(String id) => _change(
    id,
    removedNow: true,
    (_) => const BookmarksCompanion(removed: Value(false)),
  );

  /// Applies [edit] to the row of [id] when it exists and its tombstone is
  /// [removedNow]; null from [edit] means no change. Stamps and queues it.
  Future<void> _change(
    String id,
    BookmarksCompanion? Function(BookmarkRow row) edit, {
    required bool removedNow,
  }) async {
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      final row = await (_db.select(
        _db.bookmarks,
      )..where((b) => b.id.equals(id))).getSingleOrNull();
      if (row == null || row.removed != removedNow) return;
      final change = edit(row);
      if (change == null) return;
      final at = await _db.allocateStamp(_clock(), after: row.updatedAt);
      await (_db.update(_db.bookmarks)..where((b) => b.id.equals(id))).write(
        change.copyWith(updatedAt: Value(at), deviceId: Value(deviceId)),
      );
      await _db.enqueueSync(SyncKind.bookmark, id);
    });
  }

  @override
  Stream<List<Bookmark>> watchForEpisode(Uri feedUrl, String guid) {
    final query = _db.select(_db.bookmarks)
      ..where(
        (b) =>
            b.feedUrl.equals(_key(feedUrl)) &
            b.guid.equals(guid) &
            b.removed.equals(false),
      )
      ..orderBy([
        (b) => OrderingTerm.asc(b.positionMs),
        (b) => OrderingTerm.asc(b.createdAt),
        (b) => OrderingTerm.asc(b.id),
      ]);
    return query.watch().map(
      (rows) => List<Bookmark>.unmodifiable([for (final r in rows) fromRow(r)]),
    );
  }

  @override
  Stream<List<Bookmark>> watchAll({String query = ''}) {
    final select = _db.select(_db.bookmarks)
      ..where((b) => b.removed.equals(false))
      ..orderBy([
        (b) => OrderingTerm.desc(b.createdAt),
        (b) => OrderingTerm.desc(b.updatedAt),
        (b) => OrderingTerm.asc(b.id),
      ]);
    final needle = foldForSearch(query);
    return select.watch().map(
      (rows) => List<Bookmark>.unmodifiable([
        for (final r in rows)
          if (needle.isEmpty || foldForSearch(r.note).contains(needle))
            fromRow(r),
      ]),
    );
  }
}
