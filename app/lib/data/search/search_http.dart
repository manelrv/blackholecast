import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/search_repository.dart';

/// GET [url] with [userAgent] and [timeout]; returns the 2xx body decoded as
/// UTF-8 JSON. Failures become [SearchException]s (400 → invalidQuery; any
/// other non-2xx, including 401 for a wrong app token and any
/// unfollowed 3xx, → unavailable). [followRedirects] false is used for requests
/// that carry the app token. With [notFoundIsNull] a 404 returns null instead; with
/// [goneIsNull] a 410 does too.
Future<Object?> getJson(
  http.Client client,
  Uri url, {
  required String userAgent,
  required Duration timeout,
  Map<String, String> extraHeaders = const {},
  bool followRedirects = true,
  bool notFoundIsNull = false,
  bool goneIsNull = false,
}) async {
  final http.Response response;
  try {
    // With followRedirects false (our server, which gets the app token) a
    // redirect could forward the token and query to another host: it is not
    // followed and the 3xx is handled below as a server failure.
    final request = http.Request('GET', url)
      ..followRedirects = followRedirects
      ..headers.addAll({
        'User-Agent': userAgent,
        'Accept': 'application/json',
        ...extraHeaders,
      });
    // One deadline for headers and body together, so a stalled body cannot
    // stretch the fallback past [timeout].
    response = await Future(() async {
      final streamed = await client.send(request);
      return http.Response.fromStream(streamed);
    }).timeout(timeout);
  } on TimeoutException {
    throw const SearchException(
      SearchErrorKind.timeout,
      'the search timed out',
    );
  } on http.ClientException {
    throw const SearchException(SearchErrorKind.network, 'network error');
  } on IOException {
    throw const SearchException(SearchErrorKind.network, 'network error');
  }
  final status = response.statusCode;
  if (status == 400) {
    throw const SearchException(
      SearchErrorKind.invalidQuery,
      'the search text was rejected',
    );
  }
  if (status == 404 && notFoundIsNull) return null;
  if (status == 410 && goneIsNull) return null;
  if (status < 200 || status > 299) {
    throw SearchException(
      SearchErrorKind.unavailable,
      'unexpected HTTP status $status',
    );
  }
  try {
    return jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw const SearchException(
      SearchErrorKind.malformedResponse,
      'the answer is not JSON',
    );
  }
}

/// Parses [value] as an http(s) URL with a host; null otherwise.
Uri? httpUrl(String? value) {
  if (value == null) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https' ? uri : null;
}
