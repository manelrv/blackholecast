import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/search_repository.dart';
import '../../domain/share_link.dart';
import '../api/generated/exports.dart' as api;
import '../search/search_http.dart';

/// [ShareApi] over our server: `POST /v1/shares` creates a link and
/// `GET /v1/shares/{code}` resolves one. Called like the discover proxy: the
/// app token in `X-App-Token` and nothing that identifies the user, no
/// redirects followed, one deadline per call. Creating fails with a
/// [ShareException]. Resolving: a 404 is "unknown"; any other failure is a
/// [SearchException] (no network, timeout, 5xx, a body that is not the API's).
class ServerShareApi implements ShareApi {
  ServerShareApi({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.timeout = const Duration(seconds: 10),
    this.appToken = '',
  });

  final Uri baseUrl;
  final Duration timeout;

  /// Sent as `X-App-Token` only when not empty; never logged.
  final String appToken;
  final http.Client _client;
  final String _userAgent;

  @override
  Future<Uri> create(ShareRequest request) async {
    final base = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    final http.Response response;
    try {
      // A redirect would forward the token to another host: not followed, and
      // the 3xx fails below.
      final call =
          http.Request('POST', baseUrl.replace(path: '$base/v1/shares'))
            ..followRedirects = false
            ..headers.addAll({
              'User-Agent': _userAgent,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              if (appToken.isNotEmpty) 'X-App-Token': appToken,
            })
            ..body = jsonEncode(request.toJson());
      response = await Future(() async {
        return http.Response.fromStream(await _client.send(call));
      }).timeout(timeout);
    } on TimeoutException {
      throw const ShareException('the request timed out');
    } on http.ClientException {
      throw const ShareException('network error');
    } on IOException {
      throw const ShareException('network error');
    }
    // 201 a new link, 200 a repeat of the same item.
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw ShareException('unexpected HTTP status ${response.statusCode}');
    }
    try {
      final share = api.Share.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>,
      );
      final url = httpUrl(share.url);
      if (url != null) return url;
    } catch (_) {
      // falls through to the failure below
    }
    throw const ShareException('the answer does not match the API');
  }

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
