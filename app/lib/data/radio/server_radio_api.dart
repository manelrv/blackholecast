import 'package:http/http.dart' as http;

import '../../domain/radio_station.dart';
import '../../domain/search_repository.dart';
import '../api/generated/exports.dart' as api;
import '../search/search_http.dart';
import 'radio_api.dart';

/// [RadioApi] over our server (`/v1/radio/search`, `/v1/radio/featured`,
/// `/v1/radio/stations/{id}`), called like the discover proxy: the app token
/// in `X-App-Token`, no redirects followed, one deadline per call. A 400 is
/// [SearchErrorKind.invalidQuery]; any other failure status (503
/// `radio_unavailable`, 503 `radio_upstream_failed`, 401, 429...) is
/// [SearchErrorKind.unavailable]; no network, [SearchErrorKind.network] or
/// [SearchErrorKind.timeout].
class ServerRadioApi implements RadioApi {
  ServerRadioApi({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.timeout = const Duration(seconds: 8),
    this.appToken = '',
  });

  final Uri baseUrl;
  final Duration timeout;

  /// Sent as `X-App-Token` when not empty.
  final String appToken;
  final http.Client _client;
  final String _userAgent;

  Future<Object?> _get(
    List<String> segments,
    Map<String, String> query, {
    bool notFoundIsNull = false,
  }) => getJson(
    _client,
    baseUrl.replace(
      pathSegments: [
        ...baseUrl.pathSegments.where((s) => s.isNotEmpty),
        ...segments,
      ],
      queryParameters: query.isEmpty ? null : query,
    ),
    userAgent: _userAgent,
    timeout: timeout,
    followRedirects: false,
    notFoundIsNull: notFoundIsNull,
    extraHeaders: {if (appToken.isNotEmpty) 'X-App-Token': appToken},
  );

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

  static List<RadioStation> _stations(Object? json) {
    final response = _parse(
      () => api.RadioStationsResponse.fromJson(json as Map<String, Object?>),
    );
    return [for (final s in response.stations) ?radioStationFromApi(s)];
  }

  @override
  Future<List<RadioStation>> search(
    String query, {
    String? country,
    String? language,
    int limit = 20,
  }) async => _stations(
    await _get(
      const ['v1', 'radio', 'search'],
      {
        'q': query,
        'country': ?country,
        'language': ?language,
        'limit': '$limit',
      },
    ),
  );

  @override
  Future<List<RadioStation>> featured({
    required String country,
    String? language,
    int limit = 30,
  }) async => _stations(
    await _get(
      const ['v1', 'radio', 'featured'],
      {'country': country, 'language': ?language, 'limit': '$limit'},
    ),
  );

  @override
  Future<RadioStation?> station(String id) async {
    final json = await _get(
      ['v1', 'radio', 'stations', id],
      const {},
      notFoundIsNull: true,
    );
    if (json == null) return null;
    return radioStationFromApi(
      _parse(() => api.RadioStation.fromJson(json as Map<String, Object?>)),
    );
  }
}

/// The domain station of a server [station]; null when it cannot be played
/// (no http(s) stream URL, or an empty id or name). A logo that is not an
/// http(s) URL is dropped; the station stays.
RadioStation? radioStationFromApi(api.RadioStation station) {
  final stream = httpUrl(station.streamUrl);
  if (stream == null || station.id.isEmpty || station.name.trim().isEmpty) {
    return null;
  }
  return RadioStation(
    id: station.id,
    name: station.name,
    streamUrl: stream.toString(),
    homepage: httpUrl(station.homepage)?.toString(),
    favicon: httpUrl(station.favicon)?.toString(),
    countryCode: station.countryCode,
    languages: station.languages,
    tags: station.tags,
    codec: station.codec,
    bitrate: station.bitrate,
    hls: station.hls,
    curated: station.curated,
  );
}
