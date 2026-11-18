import '../../domain/search_repository.dart';

/// Tries [primary] (our server, null when not configured) and falls back to
/// [fallback] (iTunes) on every failure except a rejected query: a 400 is a
/// problem with the text, not with the source.
class FallbackSearchRepository implements SearchRepository {
  const FallbackSearchRepository({
    required this.primary,
    required this.fallback,
  });

  final SearchRepository? primary;
  final SearchRepository fallback;

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) async {
    final first = primary;
    if (first != null) {
      try {
        return dedupeByFeed(await first.search(query, limit: limit));
      } on SearchException catch (e) {
        if (e.kind == SearchErrorKind.invalidQuery) rethrow;
      }
    }
    return dedupeByFeed(await fallback.search(query, limit: limit));
  }
}
