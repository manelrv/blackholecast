import 'dart:async';

import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/podcast_repository.dart'
    show normalizeFeedUrl;

/// In-memory [BookmarkRepository]: same refusal rules as the drift one, no
/// stamps. [writes] names every call that changed something, in order.
class FakeBookmarkRepository implements BookmarkRepository {
  FakeBookmarkRepository([Iterable<Bookmark> initial = const []]) {
    var n = 0;
    for (final b in initial) {
      _rows[b.id] = (b, false, n++);
    }
    _order = n;
  }

  final _rows = <String, (Bookmark, bool, int)>{};
  final _changes = StreamController<void>.broadcast();
  var _order = 0;
  var _clock = DateTime.utc(2026, 11, 25, 12);

  /// Calls that changed something: `add`, `setNote`, `delete`, `restore`.
  final writes = <String>[];

  /// The live bookmarks, newest first.
  List<Bookmark> get current => _live(null, null, '');

  List<Bookmark> _live(Uri? feed, String? guid, String query) {
    final needle = query.toLowerCase();
    final rows = [
      for (final (b, removed, order) in _rows.values)
        if (!removed &&
            (guid == null ||
                (normalizeFeedUrl(b.feedUrl) == normalizeFeedUrl(feed!) &&
                    b.guid == guid)) &&
            (needle.isEmpty || b.note.toLowerCase().contains(needle)))
          (b, order),
    ];
    if (guid == null) {
      rows.sort((x, y) {
        final c = y.$1.createdAt.compareTo(x.$1.createdAt);
        return c != 0 ? c : y.$2.compareTo(x.$2);
      });
    } else {
      rows.sort((x, y) {
        final c = x.$1.position.compareTo(y.$1.position);
        return c != 0 ? c : x.$2.compareTo(y.$2);
      });
    }
    return List.unmodifiable([for (final r in rows) r.$1]);
  }

  @override
  Future<Bookmark> add({
    required String feedUrl,
    required String guid,
    required int positionMs,
    String note = '',
  }) async {
    final id = newBookmarkId();
    final uri = Uri.tryParse(feedUrl);
    final issues = bookmarkIssues(
      id: id,
      feedUrl: feedUrl,
      guid: guid,
      positionMs: positionMs,
      note: note,
    );
    if (issues.isNotEmpty) throw InvalidBookmarkException(issues);
    _clock = _clock.add(const Duration(seconds: 1));
    final b = Bookmark(
      id: id,
      feedUrl: normalizeFeedUrl(uri!),
      guid: guid,
      position: Duration(milliseconds: positionMs),
      note: note,
      createdAt: _clock,
    );
    _rows[id] = (b, false, _order++);
    writes.add('add');
    _changes.add(null);
    return b;
  }

  @override
  Future<void> setNote(String id, String note) async {
    if (!isValidBookmarkNote(note)) {
      throw const InvalidBookmarkException({BookmarkIssue.note});
    }
    final row = _rows[id];
    if (row == null || row.$2 || row.$1.note == note) return;
    _rows[id] = (row.$1.copyWith(note: note), false, row.$3);
    writes.add('setNote');
    _changes.add(null);
  }

  @override
  Future<void> delete(String id) async {
    final row = _rows[id];
    if (row == null || row.$2) return;
    _rows[id] = (row.$1, true, row.$3);
    writes.add('delete');
    _changes.add(null);
  }

  @override
  Future<void> restore(String id) async {
    final row = _rows[id];
    if (row == null || !row.$2) return;
    _rows[id] = (row.$1, false, row.$3);
    writes.add('restore');
    _changes.add(null);
  }

  Stream<List<Bookmark>> _watch(List<Bookmark> Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  @override
  Stream<List<Bookmark>> watchForEpisode(Uri feedUrl, String guid) =>
      _watch(() => _live(feedUrl, guid, ''));

  @override
  Stream<List<Bookmark>> watchAll({String query = ''}) =>
      _watch(() => _live(null, null, query));
}
