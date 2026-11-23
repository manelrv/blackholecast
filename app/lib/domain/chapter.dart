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

/// A position this close before a chapter's start already counts as inside
/// that chapter, for the display of the current chapter only: a seek to a
/// start can be reported a few milliseconds early (frame granularity). The
/// rule is stateless; "next" and "previous" use the real position.
const chapterTolerance = Duration(milliseconds: 250);

/// "Previous chapter" within this time of a chapter's start goes to the
/// chapter before it; later, it goes back to the start of the current one.
const chapterRestartWindow = Duration(seconds: 3);

/// Index in [chapters] of the current chapter at [position]: the one with the
/// latest start that is not after `position + chapterTolerance`; -1 before the
/// first one. [chapters] may be in any order (an ID3 table of contents can
/// list them out of time order); with equal starts the first one wins.
int chapterIndexAt(List<Chapter> chapters, Duration position) {
  final at = position + chapterTolerance;
  var index = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].start > at) continue;
    if (index < 0 || chapters[i].start > chapters[index].start) index = i;
  }
  return index;
}

/// The current chapter at [position]; null before the first one.
Chapter? chapterAt(List<Chapter> chapters, Duration position) {
  final index = chapterIndexAt(chapters, position);
  return index < 0 ? null : chapters[index];
}

/// Where "previous chapter" goes from [position]: the start of the previous
/// chapter in time when less than [chapterRestartWindow] into the current one
/// (measured on the real position), else the start of the current one. The
/// first chapter (or no chapter yet) goes to the beginning of the episode.
Duration previousChapterTarget(List<Chapter> chapters, Duration position) {
  // The chapter the real position is in (no display look-ahead).
  Duration? start;
  for (final chapter in chapters) {
    if (chapter.start <= position && (start == null || chapter.start > start)) {
      start = chapter.start;
    }
  }
  if (start == null) return Duration.zero;
  if (position - start >= chapterRestartWindow) return start;
  Duration? before;
  for (final chapter in chapters) {
    if (chapter.start < start && (before == null || chapter.start > before)) {
      before = chapter.start;
    }
  }
  return before ?? Duration.zero;
}

/// Where "next chapter" goes from [position]: the earliest start strictly
/// after the real position; null when no chapter starts later.
Duration? nextChapterTarget(List<Chapter> chapters, Duration position) {
  Duration? next;
  for (final chapter in chapters) {
    if (chapter.start > position && (next == null || chapter.start < next)) {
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
