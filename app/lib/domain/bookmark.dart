import 'dart:convert';
import 'dart:math';

import 'episode_player.dart';
import 'local_files.dart' show isLocalFeedUrl;
import 'smart_list.dart' show isSyncableFeedUrl, newSmartListId;

/// The most characters (runes, not bytes) of a bookmark note: the server's limit.
const maxBookmarkNoteLength = 1000;

/// The largest position (ms) the server takes: 2^53 - 1.
const maxBookmarkPositionMs = 9007199254740991;

/// What is wrong with a bookmark as the server would see it.
enum BookmarkIssue { id, feedUrl, guid, position, note }

/// UUID v4 in lower-case canonical form, like every client-made sync id.
String newBookmarkId([Random? random]) => newSmartListId(random);

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

// Go's unicode.IsControl (C0 and C1) except line feed, carriage return and tab.
final _noteForbidden = RegExp(
  r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]',
);

/// Whether the server accepts [note]: at most [maxBookmarkNoteLength]
/// characters, no control character other than LF, CR and tab. Empty is fine.
bool isValidBookmarkNote(String note) =>
    note.runes.length <= maxBookmarkNoteLength &&
    !_noteForbidden.hasMatch(note);

/// The problems of the given values (empty when the server would accept them).
/// The reserved feed URL of My files is the one exception to the http(s) rule
/// of [feedUrl]: such a bookmark is kept on the device and never sent (S4 of
/// I42), so the server's check does not apply to it.
Set<BookmarkIssue> bookmarkIssues({
  required String id,
  required String feedUrl,
  required String guid,
  required int positionMs,
  required String note,
}) {
  final guidBytes = utf8.encode(guid).length;
  return {
    if (!_uuid.hasMatch(id)) BookmarkIssue.id,
    if (!isLocalFeedUrl(feedUrl) && !isSyncableFeedUrl(feedUrl, plain: true))
      BookmarkIssue.feedUrl,
    if (guidBytes < 1 ||
        guidBytes > 1024 ||
        guid.contains('\u0000') ||
        utf8.encode(feedUrl).length + guidBytes > 2500)
      BookmarkIssue.guid,
    if (positionMs < 0 || positionMs > maxBookmarkPositionMs)
      BookmarkIssue.position,
    if (!isValidBookmarkNote(note)) BookmarkIssue.note,
  };
}

/// A saved moment of an episode with an optional note (S4).
class Bookmark {
  const Bookmark({
    required this.id,
    required this.feedUrl,
    required this.guid,
    required this.position,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final Uri feedUrl;
  final String guid;
  final Duration position;

  /// May be empty; at most [maxBookmarkNoteLength] characters.
  final String note;

  /// When it was made (UTC), by the clock of the device that made it.
  final DateTime createdAt;

  Bookmark copyWith({String? note}) => Bookmark(
    id: id,
    feedUrl: feedUrl,
    guid: guid,
    position: position,
    note: note ?? this.note,
    createdAt: createdAt,
  );

  @override
  bool operator ==(Object other) =>
      other is Bookmark &&
      other.id == id &&
      other.feedUrl == feedUrl &&
      other.guid == guid &&
      other.position == position &&
      other.note == note &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(id, feedUrl, guid, position, note, createdAt);

  @override
  String toString() => 'Bookmark($id, $guid @ $position)';
}

/// Thrown for input the server would refuse; nothing is stored. The input is
/// refused as given: nothing is trimmed or repaired.
class InvalidBookmarkException implements Exception {
  const InvalidBookmarkException(this.issues);

  final Set<BookmarkIssue> issues;

  @override
  String toString() => 'InvalidBookmarkException($issues)';
}

/// The bookmarks of this installation, merged with the other devices of the
/// account by sync (S18). Every write stamps the bookmark and queues it; a
/// deleted bookmark stays as a tombstone.
abstract interface class BookmarkRepository {
  /// Saves a bookmark at [positionMs] with a fresh id and the current time.
  /// [feedUrl] is checked as given (a [Uri] would already have dropped an
  /// empty `@`). Throws [InvalidBookmarkException] (nothing stored) for a value the server
  /// would refuse.
  Future<Bookmark> add({
    required String feedUrl,
    required String guid,
    required int positionMs,
    String note = '',
  });

  /// Replaces the note ([note] may be empty). Throws
  /// [InvalidBookmarkException] when it is not valid; an unknown or deleted id
  /// is ignored, and so is an equal note (no new stamp).
  Future<void> setNote(String id, String note);

  /// Deletes the bookmark (a tombstone, so the deletion syncs); an unknown or
  /// already deleted id is ignored.
  Future<void> delete(String id);

  /// Undoes [delete]: the bookmark is back as it was. A bookmark that is not
  /// deleted, or unknown, is ignored.
  Future<void> restore(String id);

  /// The bookmarks of one episode by position (then creation); emits on listen
  /// and after every change.
  Stream<List<Bookmark>> watchForEpisode(Uri feedUrl, String guid);

  /// The bookmarks that were not deleted, newest first. A non-empty [query]
  /// keeps the ones whose note contains it (case-insensitive).
  Stream<List<Bookmark>> watchAll({String query = ''});
}

/// Bookmarks the moment the player is at right now: the loaded episode at its
/// position (whole milliseconds), with an empty note. Null when nothing is
/// loaded or a radio station plays (it has no position to save). Throws [InvalidBookmarkException] for a value the server refuses.
Future<Bookmark?> bookmarkNow(
  EpisodePlayer player,
  BookmarkRepository repository,
) async {
  final state = player.state;
  final podcast = state.podcast;
  final episode = state.episode;
  if (podcast == null || episode == null || state.live) return null;
  return repository.add(
    feedUrl: podcast.feedUrl.toString(),
    guid: episode.guid,
    positionMs: state.position.inMilliseconds,
  );
}
