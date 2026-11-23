import 'podcast.dart';

/// Returns [episodes] in listening order for a podcast of [type] (S15).
///
/// - Episodic: newest first; undated episodes last.
/// - Serial: by season, then episode number, ascending. Episodes without a
///   season come first; within a season, unnumbered episodes follow the
///   numbered ones, oldest first, undated last.
///
/// Ties keep feed order. The input is not modified.
List<Episode> sortEpisodes(Iterable<Episode> episodes, PodcastType type) {
  final indexed = episodes.indexed.toList();
  final compare = switch (type) {
    PodcastType.episodic => _compareEpisodic,
    PodcastType.serial => _compareSerial,
  };
  indexed.sort((a, b) {
    final byRule = compare(a.$2, b.$2);
    return byRule != 0 ? byRule : a.$1.compareTo(b.$1);
  });
  return [for (final (_, episode) in indexed) episode];
}

int _compareEpisodic(Episode a, Episode b) =>
    _compareNullsLast(a.publishedAt, b.publishedAt, descending: true);

int _compareSerial(Episode a, Episode b) {
  final bySeason = (a.season ?? 0).compareTo(b.season ?? 0);
  if (bySeason != 0) return bySeason;
  final byNumber = _compareNullsLast(a.number, b.number);
  if (byNumber != 0) return byNumber;
  return _compareNullsLast(a.publishedAt, b.publishedAt);
}

int _compareNullsLast<T extends Comparable<Object>>(
  T? a,
  T? b, {
  bool descending = false,
}) {
  if (a == null) return b == null ? 0 : 1;
  if (b == null) return -1;
  return descending ? b.compareTo(a) : a.compareTo(b);
}

/// Returns [episodes] (in feed order) from the oldest to the newest by
/// `publishedAt`, for continuing with a podcast (D9).
///
/// Undated episodes come first. Ties, and all undated episodes among them,
/// follow the reverse of feed position, because feeds list the newest first.
/// The input is not modified.
List<Episode> publicationOrder(Iterable<Episode> episodes) {
  final indexed = episodes.indexed.toList();
  indexed.sort((a, b) {
    final da = a.$2.publishedAt;
    final db = b.$2.publishedAt;
    final byDate = switch ((da, db)) {
      (null, null) => 0,
      (null, _) => -1,
      (_, null) => 1,
      (final x?, final y?) => x.compareTo(y),
    };
    return byDate != 0 ? byDate : b.$1.compareTo(a.$1);
  });
  return [for (final (_, episode) in indexed) episode];
}
