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

/// A position this close before a chapter's start still counts as inside it:
/// a seek to a start can land a few milliseconds early (frame granularity).
const chapterTolerance = Duration(milliseconds: 500);

/// "Previous chapter" within this time of a chapter's start goes to the
/// chapter before it; later, it goes back to the start of the current one.
const chapterRestartWindow = Duration(seconds: 3);

/// Index of the chapter playing at [position] in [chapters] (ordered by
/// start): the last one that has started; -1 before the first one.
int chapterIndexAt(List<Chapter> chapters, Duration position) {
  var index = -1;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].start <= position + chapterTolerance) {
      index = i;
    } else {
      break;
    }
  }
  return index;
}

/// The chapter playing at [position]; null before the first one.
Chapter? chapterAt(List<Chapter> chapters, Duration position) {
  final index = chapterIndexAt(chapters, position);
  return index < 0 ? null : chapters[index];
}

/// Where "previous chapter" goes from [position]: the start of the previous
/// chapter when less than [chapterRestartWindow] into the current one, else
/// the start of the current one. The first chapter (or no chapter yet) goes
/// to the beginning of the episode.
Duration previousChapterTarget(List<Chapter> chapters, Duration position) {
  final index = chapterIndexAt(chapters, position);
  if (index < 0) return Duration.zero;
  final start = chapters[index].start;
  if (position - start >= chapterRestartWindow) return start;
  return index == 0 ? Duration.zero : chapters[index - 1].start;
}

/// Where "next chapter" goes from [position]; null in the last chapter.
Duration? nextChapterTarget(List<Chapter> chapters, Duration position) {
  final next = chapterIndexAt(chapters, position) + 1;
  return next < chapters.length ? chapters[next].start : null;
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
