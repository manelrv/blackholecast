import 'package:http/http.dart' as http;

import '../../domain/search_repository.dart';
import '../api/generated/exports.dart';
import 'search_http.dart';

/// Searches through our server (`GET /v1/search/podcasts`), which proxies
/// Podcast Index so the key never ships in the app.
class ServerSearchRepository implements SearchRepository {
  ServerSearchRepository({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.timeout = const Duration(seconds: 8),
    this.appToken = '',
  });

  final Uri baseUrl;
  final Duration timeout;

  /// Sent as `X-App-Token` only when non-empty; never logged.
  final String appToken;
  final http.Client _client;
  final String _userAgent;

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) async {
    final base = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    final url = baseUrl.replace(
      path: '$base/v1/search/podcasts',
      queryParameters: {'q': query, 'limit': '$limit'},
    );
    final json = await getJson(
      _client,
      url,
      userAgent: _userAgent,
      timeout: timeout,
      followRedirects: false,
      extraHeaders: {if (appToken.isNotEmpty) 'X-App-Token': appToken},
    );
    final SearchResponse response;
    try {
      response = SearchResponse.fromJson(json as Map<String, Object?>);
    } catch (_) {
      throw const SearchException(
        SearchErrorKind.malformedResponse,
        'the answer does not match the API',
      );
    }
    return [
      for (final item in response.results)
        if (httpUrl(item.feedUrl) case final feedUrl?)
          SearchResult(
            feedUrl: feedUrl,
            title: item.title,
            author: item.author,
            imageUrl: httpUrl(item.imageUrl),
            description: item.description,
            episodeCount: item.episodeCount,
            language: item.language,
            source: SearchSource.server,
          ),
    ];
  }
}
