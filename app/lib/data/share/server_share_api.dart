import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/share_link.dart';
import '../api/generated/exports.dart' as api;
import '../search/search_http.dart' show httpUrl;

/// Share links through our server (`POST /v1/shares`). Like discover, the
/// request carries the app token and nothing that identifies the user.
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

  /// Sent as `X-App-Token` only when non-empty; never logged.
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
}

/// A build without a server: sharing fails as unavailable.
class UnconfiguredShareApi implements ShareApi {
  const UnconfiguredShareApi();

  @override
  Future<Uri> create(ShareRequest request) =>
      Future.error(const ShareException('no server configured'));
}
