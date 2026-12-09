import 'dart:async';

import 'package:http/http.dart' as http;

/// Asks a server how big the audio file it serves is, without downloading
/// it: a GET of the first byte (`Range: bytes=0-0`), whose `Content-Range`
/// carries the total. Used to tell an iVoox preview from the whole episode
/// before playing (`domain/ivoox_preview.dart`).
///
/// Redirects are followed by hand so the Range header goes with every hop
/// (iVoox redirects to its CDN twice).
class IvooxPreviewProbe {
  IvooxPreviewProbe({
    required this._client,
    required this._userAgent,
    this._timeout = const Duration(seconds: 10),
  });

  final http.Client _client;
  final String _userAgent;
  final Duration _timeout;

  static const _maxRedirects = 5;
  static final _total = RegExp(r'^bytes\s+\d+-\d+/(\d+)$');

  /// The size in bytes of the file served at [url], or null when it cannot
  /// be told (error status, unknown total, network failure, timeout).
  Future<int?> servedBytes(Uri url) async {
    try {
      return await _servedBytes(url).timeout(_timeout);
    } catch (_) {
      return null;
    }
  }

  Future<int?> _servedBytes(Uri start) async {
    var url = start;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (url.scheme != 'http' && url.scheme != 'https') return null;
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers['User-Agent'] = _userAgent
        ..headers['Range'] = 'bytes=0-0';
      final response = await _client.send(request);
      // Only the headers matter: stop the body.
      unawaited(response.stream.listen(null).cancel().catchError((_) {}));
      final status = response.statusCode;
      if (const {301, 302, 303, 307, 308}.contains(status)) {
        final location = response.headers['location'];
        if (location == null) return null;
        url = url.resolve(location);
        continue;
      }
      if (status == 206) {
        final range = response.headers['content-range']?.trim();
        final total = range == null ? null : _total.firstMatch(range);
        return total == null ? null : int.parse(total.group(1)!);
      }
      if (status == 200) return response.contentLength;
      return null;
    }
    return null;
  }
}
