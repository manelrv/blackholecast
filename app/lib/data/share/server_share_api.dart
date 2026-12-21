import 'package:http/http.dart' as http;

import '../../domain/search_repository.dart';
import '../../domain/share_link.dart';
import '../api/generated/exports.dart' as api;
import '../search/search_http.dart';

/// [ShareApi] over our server (`GET /v1/shares/{code}`), called like the
/// discover proxy: the app token in `X-App-Token`, no redirects followed, one
/// deadline per call. A 404 is "unknown"; any other failure is a
/// [SearchException] (no network, timeout, 5xx, a body that is not the API's).
class ServerShareApi implements ShareApi {
  ServerShareApi({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.timeout = const Duration(seconds: 8),
    this.appToken = '',
  });

  final Uri baseUrl;
  final Duration timeout;

  /// Sent as `X-App-Token` when not empty; never logged.
  final String appToken;
  final http.Client _client;
  final String _userAgent;

  @override
  Future<SharedItem?> byCode(String code) async {
    final base = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    final json = await getJson(
      _client,
      baseUrl.replace(path: '$base/v1/shares/${Uri.encodeComponent(code)}'),
      userAgent: _userAgent,
      timeout: timeout,
      followRedirects: false,
      notFoundIsNull: true,
      extraHeaders: {if (appToken.isNotEmpty) 'X-App-Token': appToken},
    );
    if (json == null) return null;
    final api.Share record;
    try {
      record = api.Share.fromJson(json as Map<String, Object?>);
    } catch (_) {
      throw const SearchException(
        SearchErrorKind.malformedResponse,
        'the answer does not match the API',
      );
    }
    return sharedItemFromApi(record);
  }
}

/// The domain item of a server [record]; null when this version cannot open
/// it: a kind it does not know, or an identity missing or malformed for its
/// kind (an episode needs a feed and a GUID, a podcast a feed, a radio a
/// station).
SharedItem? sharedItemFromApi(api.Share record) {
  final kind = switch (record.kind) {
    'episode' => SharedKind.episode,
    'podcast' => SharedKind.podcast,
    'radio' => SharedKind.radio,
    _ => null,
  };
  if (kind == null) return null;
  final feed = httpUrl(record.feedUrl);
  final guid = _text(record.episodeGuid);
  final station = _text(record.stationId);
  final valid = switch (kind) {
    SharedKind.episode => feed != null && guid != null,
    SharedKind.podcast => feed != null,
    SharedKind.radio => station != null,
  };
  if (!valid) return null;
  return SharedItem(
    kind: kind,
    code: record.code,
    title: record.title,
    feedUrl: kind == SharedKind.radio ? null : feed,
    episodeGuid: kind == SharedKind.episode ? guid : null,
    podcastGuid: _text(record.podcastGuid),
    stationId: kind == SharedKind.radio ? station : null,
    podcastTitle: _text(record.podcastTitle),
    imageUrl: httpUrl(record.imageUrl),
    description: _text(record.description),
  );
}

String? _text(String? value) =>
    value == null || value.trim().isEmpty ? null : value;
