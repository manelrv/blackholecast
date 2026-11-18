import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/search_repository.dart';

/// GET [url] with [userAgent] and [timeout]; returns the 2xx body decoded as
/// UTF-8 JSON. Failures become [SearchException]s (400 → invalidQuery).
Future<Object?> getJson(
  http.Client client,
  Uri url, {
  required String userAgent,
  required Duration timeout,
}) async {
  final http.Response response;
  try {
    response = await client
        .get(
          url,
          headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
        )
        .timeout(timeout);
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
