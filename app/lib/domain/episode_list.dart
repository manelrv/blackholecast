/// Pure logic of the podcast screen's episode list (S5): the display title,
/// the filter tabs, the sort order and the local search.
library;

import 'download.dart';
import 'episode_order.dart';
import 'episode_state_repository.dart';
import 'library_view.dart' show foldForSearch;
import 'plain_text.dart';
import 'podcast.dart';

/// Characters that may separate a podcast-name prefix from the rest of an
/// episode title (besides white space).
const _separators = '-–—:|#·';

bool _isSeparator(String char) =>
    char.trim().isEmpty || _separators.contains(char);

/// The title to show for [episodeTitle] in the list of [podcastTitle].
///
/// When the episode title starts with the podcast title (case-insensitive,
/// exact characters) followed by white space or a separator (`-`, `–`, `—`,
/// `:`, `|`, `#`, `·`), that prefix and the separators after it are
/// dropped: `Show - 12 Topic` becomes `12 Topic`. A title that is only the
/// podcast title, or whose remainder would be empty, is returned unchanged,
/// as is a title where the podcast name is just the start of a longer word.
String displayEpisodeTitle(String podcastTitle, String episodeTitle) {
  final prefix = decodeHtmlEntities(podcastTitle).trim();
  final decoded = decodeHtmlEntities(episodeTitle);
  final title = decoded.trim();
  if (prefix.isEmpty || title.length <= prefix.length) return decoded;
  if (title.substring(0, prefix.length).toLowerCase() != prefix.toLowerCase()) {
    return decoded;
  }
  final rest = title.substring(prefix.length);
  // The name must end where the rest starts: a separator or a space follows.
  if (!_isSeparator(rest[0])) return decoded;
  var start = 0;
  while (start < rest.length && _isSeparator(rest[start])) {
    start++;
  }
  final stripped = rest.substring(start).trim();
  return stripped.isEmpty ? decoded : stripped;
}

/// The filter tabs of the podcast screen.
enum EpisodeFilter {
  /// Not played and not archived.
  unplayed,

  /// Started (a saved position), not played, not archived.
  inProgress,

  /// Has a completed download.
  downloaded,

  /// Every episode that is not archived.
  all,
}

/// Whether an episode with [state] and [download] belongs to [filter].
/// Archived episodes belong to no filter: they are only listed by the
/// "Show archived" toggle.
bool episodeFilter(
  EpisodeFilter filter,
  EpisodeState state,
  EpisodeDownload? download,
) {
  if (state.archived) return false;
  return switch (filter) {
    EpisodeFilter.unplayed => !state.played,
    EpisodeFilter.inProgress => !state.played && state.position > Duration.zero,
    EpisodeFilter.downloaded => download?.status == DownloadStatus.downloaded,
    EpisodeFilter.all => true,
  };
}

/// The episodes of [filter], in the order given.
List<Episode> filterEpisodes(
  Iterable<Episode> episodes,
  EpisodeFilter filter, {
  Map<String, EpisodeState> states = const {},
  Map<String, EpisodeDownload> downloads = const {},
}) => [
  for (final e in episodes)
    if (episodeFilter(
      filter,
      states[e.guid] ?? const EpisodeState(),
      downloads[e.guid],
    ))
      e,
];

/// Sort order chosen in the filter menu: by publication date or by episode
/// duration.
enum EpisodeSort { newest, oldest, longest, shortest }

/// The order stored under [name]; null for null or a name this build does not
/// know (which reads as "follow the default order").
EpisodeSort? parseEpisodeSort(String? name) {
  for (final sort in EpisodeSort.values) {
    if (sort.name == name) return sort;
  }
  return null;
}

/// The direction a podcast of [type] follows when it has no order of its own
/// (D45): an episodic podcast follows the [global] default (newest first until
/// the listener changes it), a serial one is in listening order (oldest
/// first), whatever the global default is.
EpisodeSort defaultEpisodeSort(
  PodcastType type, {
  EpisodeSort global = EpisodeSort.newest,
}) => switch (type) {
  PodcastType.episodic => global,
  PodcastType.serial => EpisodeSort.oldest,
};

/// The order to sort a podcast of [type] by, for [sortEpisodesBy]: its [own]
/// order if it has one; else the [globalDefault] for an episodic podcast; else
/// null for a serial one, which keeps its listening order (S2, S3).
EpisodeSort? episodeSortFor(
  PodcastType type, {
  EpisodeSort? own,
  required EpisodeSort globalDefault,
}) =>
    own ??
    switch (type) {
      PodcastType.episodic => globalDefault,
      PodcastType.serial => null,
    };

/// Returns [episodes] sorted by [sort] (`null`: the podcast's own listening
/// order, see [sortEpisodes]). With a chosen order it is by publication time
/// ([EpisodeSort.newest], [EpisodeSort.oldest]) or by duration
/// ([EpisodeSort.longest], [EpisodeSort.shortest]); undated or unknown-length
/// episodes come last either way, ties in feed order (equal durations: newest
/// first, then feed order).
List<Episode> sortEpisodesBy(
  Iterable<Episode> episodes,
  PodcastType type,
  EpisodeSort? sort,
) {
  if (sort == null) return sortEpisodes(episodes, type);
  final indexed = episodes.indexed.toList();
  int byDate(Episode a, Episode b, {required bool newestFirst}) =>
      switch ((a.publishedAt, b.publishedAt)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => newestFirst ? y.compareTo(x) : x.compareTo(y),
      };
  int byLength(Episode a, Episode b, {required bool longestFirst}) =>
      switch ((a.duration, b.duration)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => longestFirst ? y.compareTo(x) : x.compareTo(y),
      };
  indexed.sort((a, b) {
    final primary = switch (sort) {
      EpisodeSort.newest => byDate(a.$2, b.$2, newestFirst: true),
      EpisodeSort.oldest => byDate(a.$2, b.$2, newestFirst: false),
      EpisodeSort.longest => byLength(a.$2, b.$2, longestFirst: true),
      EpisodeSort.shortest => byLength(a.$2, b.$2, longestFirst: false),
    };
    if (primary != 0) return primary;
    if (sort == EpisodeSort.longest || sort == EpisodeSort.shortest) {
      final d = byDate(a.$2, b.$2, newestFirst: true);
      if (d != 0) return d;
    }
    return a.$1.compareTo(b.$1);
  });
  return [for (final (_, e) in indexed) e];
}

/// The episodes whose title contains [query] (ignoring case, accents and
/// leading and trailing white space); an empty query keeps every episode.
List<Episode> searchEpisodes(Iterable<Episode> episodes, String query) {
  final needle = foldForSearch(query.trim());
  if (needle.isEmpty) return episodes.toList();
  return [
    for (final e in episodes)
      if (foldForSearch(e.title).contains(needle)) e,
  ];
}

/// How many episodes are unplayed (the "Unplayed (n)" tab).
int unplayedCount(
  Iterable<Episode> episodes,
  Map<String, EpisodeState> states,
) => episodes
    .where((e) => episodeFilter(EpisodeFilter.unplayed, _of(states, e), null))
    .length;

EpisodeState _of(Map<String, EpisodeState> states, Episode e) =>
    states[e.guid] ?? const EpisodeState();

/// Downloaded episodes of a podcast and the bytes they use, for the meta line
/// of the header. Only completed downloads count.
({int count, int bytes}) downloadedTotals(Iterable<EpisodeDownload> downloads) {
  var count = 0;
  var bytes = 0;
  for (final d in downloads) {
    if (d.status != DownloadStatus.downloaded) continue;
    count++;
    bytes += d.bytes;
  }
  return (count: count, bytes: bytes);
}
