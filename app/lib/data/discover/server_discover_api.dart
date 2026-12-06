import 'package:http/http.dart' as http;

import '../../domain/discover.dart';
import '../../domain/search_repository.dart';
import '../api/generated/exports.dart' as api;
import '../search/search_http.dart';

/// Discover through our server (`/v1/discover/*`, `/v1/podcasts/byguid`),
/// which proxies Podcast Index. The request carries the app token like
/// search and nothing that identifies the user.
class ServerDiscoverApi implements DiscoverApi {
  ServerDiscoverApi({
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

  Future<Object?> _get(
    String path,
    Map<String, String> query, {
    bool notFoundIsNull = false,
  }) {
    final base = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    return getJson(
      _client,
      baseUrl.replace(
        path: '$base$path',
        queryParameters: query.isEmpty ? null : query,
      ),
      userAgent: _userAgent,
      timeout: timeout,
      followRedirects: false,
      notFoundIsNull: notFoundIsNull,
      extraHeaders: {if (appToken.isNotEmpty) 'X-App-Token': appToken},
    );
  }

  static T _parse<T>(T Function() read) {
    try {
      return read();
    } catch (_) {
      throw const SearchException(
        SearchErrorKind.malformedResponse,
        'the answer does not match the API',
      );
    }
  }

  static DiscoverPodcast? _podcast(
    String feedUrl, {
    required String title,
    String? author,
    String? artwork,
    String? language,
    List<DiscoverCategory> categories = const [],
    String? guid,
    num? score,
  }) {
    final feed = httpUrl(feedUrl);
    if (feed == null) return null;
    return DiscoverPodcast(
      feedUrl: feed,
      title: title,
      author: author,
      imageUrl: httpUrl(artwork),
      language: language,
      categories: categories,
      podcastGuid: guid,
      trendScore: score,
    );
  }

  static DiscoverPodcast? _fromApi(api.DiscoverPodcast p) => _podcast(
    p.feedUrl,
    title: p.title,
    author: p.author,
    artwork: p.artwork,
    language: p.language,
    categories: [for (final c in p.categories) DiscoverCategory(c.id, c.name)],
    guid: p.podcastGuid,
    score: p.trendScore,
  );

  @override
  Future<List<DiscoverPodcast>> trending({
    required List<String> languages,
    int? category,
    int max = 30,
  }) async {
    final json = await _get('/v1/discover/trending', {
      if (languages.isNotEmpty) 'lang': languages.join(','),
      'cat': ?category?.toString(),
      'max': '$max',
    });
    final response = _parse(
      () => api.TrendingResponse.fromJson(json as Map<String, Object?>),
    );
    return [for (final p in response.podcasts) ?_fromApi(p)];
  }

  @override
  Future<List<DiscoverPodcast>> homeSuggestions({
    String? language,
    int max = 8,
  }) async {
    final json = await _get('/v1/discover/home', {
      'lang': ?language,
      'max': '$max',
    });
    final response = _parse(
      () => api.TrendingResponse.fromJson(json as Map<String, Object?>),
    );
    return [for (final p in response.podcasts) ?_fromApi(p)];
  }

  @override
  Future<List<DiscoverPodcast>> newShows({
    required List<String> languages,
    int max = 30,
  }) async {
    final json = await _get('/v1/discover/newshows', {
      if (languages.isNotEmpty) 'lang': languages.join(','),
      'max': '$max',
    });
    final response = _parse(
      () => api.TrendingResponse.fromJson(json as Map<String, Object?>),
    );
    return [for (final p in response.podcasts) ?_fromApi(p)];
  }

  @override
  Future<List<DiscoverCategory>> categories() async {
    final json = await _get('/v1/discover/categories', const {});
    final response = _parse(
      () => api.CategoriesResponse.fromJson(json as Map<String, Object?>),
    );
    return [
      for (final c in response.categories) DiscoverCategory(c.id, c.name),
    ];
  }

  @override
  Future<DiscoverPodcast?> byGuid(String guid) async {
    final json = await _get('/v1/podcasts/byguid', {
      'guid': guid,
    }, notFoundIsNull: true);
    if (json == null) return null;
    return _fromApi(
      _parse(() => api.DiscoverPodcast.fromJson(json as Map<String, Object?>)),
    );
  }

  @override
  Future<List<DiscoverPodcast>> byPerson(String name) async {
    final json = await _get('/v1/discover/byperson', {'q': name});
    final response = _parse(
      () => api.PersonResponse.fromJson(json as Map<String, Object?>),
    );
    return [
      for (final p in response.podcasts)
        if (p.feedUrl != null)
          ?_podcast(
            p.feedUrl!,
            title: p.title,
            artwork: p.imageUrl,
            language: p.language,
          ),
    ];
  }
}
