import 'dart:async';

import 'package:blackholecast/domain/search_repository.dart';

/// Search double for widget tests: no network.
///
/// [search] records the query, waits for [gate] if set, throws [error] if
/// set, else returns [results].
class FakeSearchRepository implements SearchRepository {
  FakeSearchRepository([this.results = const []]);

  List<SearchResult> results;
  Object? error;
  Future<void>? gate;
  final queries = <String>[];

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) async {
    queries.add(query);
    await gate;
    final failure = error;
    if (failure != null) throw failure;
    return results;
  }
}

SearchResult resultOf(
  String title, {
  String? author,
  int? episodeCount,
  String? feedUrl,
  String? description,
  Uri? imageUrl,
}) => SearchResult(
  feedUrl: Uri.parse(
    feedUrl ?? 'https://example.com/${title.toLowerCase()}.xml',
  ),
  title: title,
  author: author,
  episodeCount: episodeCount,
  description: description,
  imageUrl: imageUrl,
  source: SearchSource.server,
);
