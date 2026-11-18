/// Finding podcasts by name (product spec S1). Nothing is stored.
library;

import 'podcast_repository.dart' show normalizeFeedUrl;

/// Where a result came from.
enum SearchSource { server, itunes }

/// A podcast found by a search; subscribing goes through its [feedUrl].
class SearchResult {
  const SearchResult({
    required this.feedUrl,
    required this.title,
    required this.source,
    this.author,
    this.imageUrl,
    this.description,
    this.episodeCount,
    this.language,
  });

  /// Always http or https.
  final Uri feedUrl;
  final String title;
  final String? author;
  final Uri? imageUrl;
  final String? description;
  final int? episodeCount;
  final String? language;
  final SearchSource source;
}

enum SearchErrorKind {
  /// The source rejected the query (HTTP 400); never retried elsewhere.
  invalidQuery,

  /// The source is not configured.
  notConfigured,

  /// The source answered with a failure status (5xx, 429...).
  unavailable,
  timeout,
  network,

  /// The answer could not be read.
  malformedResponse,
}

/// Thrown by [SearchRepository.search]. The message never contains the query.
class SearchException implements Exception {
  const SearchException(this.kind, this.message);

  final SearchErrorKind kind;
  final String message;

  @override
  String toString() => 'SearchException(${kind.name}): $message';
}

/// [results] without repeated feeds (same [normalizeFeedUrl]), keeping the
/// first occurrence of each.
List<SearchResult> dedupeByFeed(Iterable<SearchResult> results) {
  final seen = <Uri>{};
  return [
    for (final result in results)
      if (seen.add(normalizeFeedUrl(result.feedUrl))) result,
  ];
}

abstract interface class SearchRepository {
  /// Podcasts matching [query], best first, at most [limit] (1..50).
  ///
  /// Throws [SearchException] on failure.
  Future<List<SearchResult>> search(String query, {int limit = 20});
}
