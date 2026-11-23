/// Chapters of an episode (S8): the model, the navigation rules and the
/// interface that finds them.
///
/// Pure Dart: no Flutter, I/O or storage concerns.
library;

import 'podcast.dart';

/// One chapter of an episode.
class Chapter {
  const Chapter({
    required this.start,
    required this.title,
    this.end,
    this.imageUrl,
    this.url,
  });

  final Duration start;

  /// Where the chapter ends, when the source says so.
  final Duration? end;

  /// May be empty: the source gave none (the UI numbers such chapters).
  final String title;

  /// Image of the chapter (`podcast:chapters` JSON `img`), http(s) only.
  final Uri? imageUrl;

  /// Link of the chapter, http(s) only.
  final Uri? url;

  @override
  bool operator ==(Object other) =>
      other is Chapter &&
      other.start == start &&
      other.end == end &&
      other.title == title &&
      other.imageUrl == imageUrl &&
      other.url == url;

  @override
  int get hashCode => Object.hash(start, end, title, imageUrl, url);

  @override
  String toString() => 'Chapter($start, $title)';
}

/// Right after a seek to a chapter's start the audio can report a position a
/// few milliseconds before it (frame granularity). Only for that case, a
/// position this close before the target of the last seek counts as being at
/// the target (see `seekedTo`); in every other case positions are exact.
const chapterTolerance = Duration(milliseconds: 500);

/// "Previous chapter" within this time of a chapter's start goes to the
/// chapter before it; later, it goes back to the start of the current one.
const chapterRestartWindow = Duration(seconds: 3);

/// [position], moved to [seekedTo] when it is just short of it (see
/// [chapterTolerance]).
Duration _effective(Duration position, Duration? seekedTo) =>
    seekedTo != null &&
        position < seekedTo &&
        seekedTo - position <= chapterTolerance
    ? seekedTo
    : position;

/// Index in [chapters] of the chapter playing at [position]: the one with the
/// latest start that is not after it; -1 before the first one. [chapters] may
/// be in any order (an ID3 table of contents can list them out of time
/// order); with equal starts the first one wins. [seekedTo] is the target of
/// the last seek, if known: the only case where a position slightly before a
/// start still counts as inside the chapter.
int chapterIndexAt(
  List<Chapter> chapters,
  Duration position, {
  Duration? seekedTo,
}) {
  final at = _effective(position, seekedTo);
  var index = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].start > at) continue;
    if (index < 0 || chapters[i].start > chapters[index].start) index = i;
  }
  return index;
}

/// The chapter playing at [position]; null before the first one.
Chapter? chapterAt(
  List<Chapter> chapters,
  Duration position, {
  Duration? seekedTo,
}) {
  final index = chapterIndexAt(chapters, position, seekedTo: seekedTo);
  return index < 0 ? null : chapters[index];
}

/// Where "previous chapter" goes from [position]: the start of the previous
/// chapter in time when less than [chapterRestartWindow] into the current one,
/// else the start of the current one. The first chapter (or no chapter yet)
/// goes to the beginning of the episode.
Duration previousChapterTarget(
  List<Chapter> chapters,
  Duration position, {
  Duration? seekedTo,
}) {
  final at = _effective(position, seekedTo);
  final index = chapterIndexAt(chapters, at);
  if (index < 0) return Duration.zero;
  final start = chapters[index].start;
  if (at - start >= chapterRestartWindow) return start;
  Duration? before;
  for (final chapter in chapters) {
    if (chapter.start < start && (before == null || chapter.start > before)) {
      before = chapter.start;
    }
  }
  return before ?? Duration.zero;
}

/// Where "next chapter" goes from [position]: the earliest start after the
/// actual position; null when no chapter starts later.
Duration? nextChapterTarget(
  List<Chapter> chapters,
  Duration position, {
  Duration? seekedTo,
}) {
  final at = _effective(position, seekedTo);
  Duration? next;
  for (final chapter in chapters) {
    if (chapter.start > at && (next == null || chapter.start < next)) {
      next = chapter.start;
    }
  }
  return next;
}

/// Finds the chapters of an episode (S8). Nothing here throws: no chapters
/// is an empty list.
abstract interface class EpisodeChapters {
  /// The chapters of [episode] of the podcast [feedUrl], in order: from the
  /// episode's `podcast:chapters` file, else from the chapters embedded in
  /// the audio (ID3). A downloaded episode uses what was saved with it.
  Future<List<Chapter>> load(Uri feedUrl, Episode episode);

  /// Saves the `podcast:chapters` file of a downloaded [episode] next to its
  /// download, so the chapters work offline. Does nothing when the episode
  /// has none, it is already saved, or the episode is not downloaded.
  Future<void> saveForDownload(Uri feedUrl, Episode episode);
}
