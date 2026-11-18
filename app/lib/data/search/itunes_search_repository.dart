import 'package:http/http.dart' as http;

import '../../domain/search_repository.dart';
import 'search_http.dart';

/// Searches the Apple iTunes Search API directly (no key).
class ItunesSearchRepository implements SearchRepository {
  ItunesSearchRepository({
    required this._client,
    required this._userAgent,
    this.timeout = const Duration(seconds: 8),
  });

  final Duration timeout;
  final http.Client _client;
  final String _userAgent;

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) async {
    final url = Uri.https('itunes.apple.com', '/search', {
      'media': 'podcast',
      'entity': 'podcast',
      'term': query,
      'limit': '$limit',
    });
    final json = await getJson(
      _client,
      url,
      userAgent: _userAgent,
      timeout: timeout,
    );
    if (json is! Map || json['results'] is! List) {
      throw const SearchException(
        SearchErrorKind.malformedResponse,
        'the answer does not match the iTunes format',
      );
    }
    final results = <SearchResult>[];
    for (final item in json['results'] as List) {
      if (item is! Map) continue;
      final feedUrl = httpUrl(_string(item['feedUrl']));
      final title =
          _string(item['collectionName']) ?? _string(item['trackName']);
      if (feedUrl == null || title == null) continue;
      final count = item['trackCount'];
      results.add(
        SearchResult(
          feedUrl: feedUrl,
          title: title,
          author: _string(item['artistName']),
          imageUrl: httpUrl(
            _string(item['artworkUrl600']) ?? _string(item['artworkUrl100']),
          ),
          episodeCount: count is int ? count : null,
          source: SearchSource.itunes,
        ),
      );
    }
    return dedupeByFeed(results);
  }

  static String? _string(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;
}
