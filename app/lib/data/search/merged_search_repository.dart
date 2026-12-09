import 'dart:async';

import '../../domain/library_view.dart' show foldForSearch;
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/search_repository.dart';

/// Queries our server (Podcast Index) and iTunes at the same time and joins
/// both answers (product spec S1, S5).
///
/// - Each source has its own [deadline]: a slow or failing one is left out and
///   the other still answers.
/// - Order: the two lists are interleaved rank by rank, Podcast Index first on
///   each rank, so the best hit of each directory stays on top; a podcast
///   found by both sits at its better rank.
/// - The same podcast in both is listed once, on the Podcast Index entry
///   (missing fields filled from iTunes), with the iTunes feed kept in
///   [SearchResult.alternateFeedUrls] when it differs.
/// - A rejected query (400) from the server surfaces, as before. When every
///   source fails, the iTunes error surfaces.
class MergedSearchRepository implements SearchRepository {
  const MergedSearchRepository({
    required this.primary,
    required this.secondary,
    this.deadline = const Duration(seconds: 5),
  });

  /// Our server, null when not configured.
  final SearchRepository? primary;
  final SearchRepository secondary;
  final Duration deadline;

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) async {
    final first = primary;
    final (firstOutcome, secondOutcome) = await (
      first == null
          ? Future.value(_Outcome.failed(null))
          : _run(first, query, limit),
      _run(secondary, query, limit),
    ).wait;
    final rejected = firstOutcome.error;
    if (rejected != null && rejected.kind == SearchErrorKind.invalidQuery) {
      throw rejected;
    }
    final a = firstOutcome.results;
    final b = secondOutcome.results;
    if (a == null && b == null) throw secondOutcome.error!;
    return _merge(a ?? const [], b ?? const []).take(limit).toList();
  }

  Future<_Outcome> _run(
    SearchRepository source,
    String query,
    int limit,
  ) async {
    try {
      final results = await source
          .search(query, limit: limit)
          .timeout(
            deadline,
            onTimeout: () => throw const SearchException(
              SearchErrorKind.timeout,
              'the search timed out',
            ),
          );
      return _Outcome.ok(dedupeByFeed(results));
    } on SearchException catch (e) {
      return _Outcome.failed(e);
    } catch (_) {
      return _Outcome.failed(
        const SearchException(SearchErrorKind.unavailable, 'search failed'),
      );
    }
  }
}

class _Outcome {
  _Outcome.ok(this.results) : error = null;
  _Outcome.failed(this.error) : results = null;

  final List<SearchResult>? results;
  final SearchException? error;
}

/// Joins [a] (Podcast Index) and [b] (iTunes); see [MergedSearchRepository].
List<SearchResult> _merge(List<SearchResult> a, List<SearchResult> b) {
  final entries = <(int rank, int order, SearchResult result)>[
    for (var i = 0; i < a.length; i++) (i, 0, a[i]),
  ];
  final matched = <int>{};
  for (var j = 0; j < b.length; j++) {
    final other = b[j];
    var found = -1;
    for (var i = 0; i < a.length && found < 0; i++) {
      if (!matched.contains(i) && _samePodcast(a[i], other)) found = i;
    }
    if (found < 0) {
      entries.add((j, 1, other));
      continue;
    }
    matched.add(found);
    final (rank, order, base) = entries[found];
    entries[found] = (rank < j ? rank : j, order, _join(base, other));
  }
  // Dart's sort is not stable: the explicit tie-break keeps it deterministic.
  entries.sort((x, y) {
    final byRank = x.$1.compareTo(y.$1);
    if (byRank != 0) return byRank;
    return x.$2.compareTo(y.$2);
  });
  return [for (final e in entries) e.$3];
}

/// Same normalized feed URL, or same folded title and author (an author that
/// one directory does not give does not tell the shows apart).
bool _samePodcast(SearchResult a, SearchResult b) {
  if (normalizeFeedUrl(a.feedUrl) == normalizeFeedUrl(b.feedUrl)) return true;
  if (foldForSearch(a.title.trim()) != foldForSearch(b.title.trim())) {
    return false;
  }
  final x = a.author?.trim(), y = b.author?.trim();
  if (x == null || x.isEmpty || y == null || y.isEmpty) return true;
  return foldForSearch(x) == foldForSearch(y);
}

SearchResult _join(SearchResult base, SearchResult other) {
  final sameFeed =
      normalizeFeedUrl(base.feedUrl) == normalizeFeedUrl(other.feedUrl);
  return SearchResult(
    feedUrl: base.feedUrl,
    title: base.title,
    source: base.source,
    author: base.author ?? other.author,
    imageUrl: base.imageUrl ?? other.imageUrl,
    description: base.description ?? other.description,
    episodeCount: base.episodeCount ?? other.episodeCount,
    language: base.language ?? other.language,
    alternateFeedUrls: sameFeed ? const [] : [other.feedUrl],
  );
}
