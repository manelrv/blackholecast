import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../app/app_info.dart' show userAgent;
import '../../domain/radio_station.dart';
import '../network/platform_http_client.dart';

/// Finds the stream behind a station URL (S4.6): a `.pls` or `.m3u` playlist
/// is fetched and replaced by the first stream it names; anything else is the
/// stream itself.
///
/// A playlist URL that answers with audio is a stream that happens to be
/// named like a playlist: it is used as it is. A playlist is read up to
/// [maxBytes] and within [timeout]; one that names no stream, or is not
/// readable, throws [FormatException] or the transport error, which the
/// player treats like any failed connection attempt. A playlist that names
/// another playlist is followed up to [maxHops] times.
class StreamResolver {
  StreamResolver({
    http.Client Function()? createClient,
    this.timeout = const Duration(seconds: 10),
    this.maxBytes = 64 * 1024,
    this.maxHops = 3,
  }) : _createClient = createClient ?? createPlatformHttpClient;

  final http.Client Function() _createClient;
  final Duration timeout;
  final int maxBytes;
  final int maxHops;
  http.Client? _client;

  /// The URL to play for [url].
  Future<String> resolve(String url) async {
    var current = Uri.parse(url);
    for (var hop = 0; hop <= maxHops; hop++) {
      if (!isPlaylistUrl(current)) return current.toString();
      final next = await _read(current);
      if (next == null) return current.toString();
      current = next;
    }
    throw const FormatException('Too many nested playlists');
  }

  /// The stream [playlist] names; null when the URL serves audio itself.
  Future<Uri?> _read(Uri playlist) async {
    final client = _client ??= _createClient();
    final request = http.Request('GET', playlist)
      ..headers['User-Agent'] = userAgent;
    final response = await client.send(request).timeout(timeout);
    final type = (response.headers['content-type'] ?? '').toLowerCase();
    // audio/x-mpegurl, audio/mpegurl and audio/x-scpls are playlists; other
    // audio is the stream.
    final isPlaylistType =
        type.contains('mpegurl') ||
        type.contains('scpls') ||
        type.contains('pls');
    if (type.startsWith('audio/') && !isPlaylistType) {
      // Not read: drop the connection (the player opens its own).
      unawaited(response.stream.listen((_) {}).cancel());
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length >= maxBytes) break;
    }
    if (bytes.length > maxBytes) bytes.length = maxBytes;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'Playlist answered ${response.statusCode}',
        playlist,
      );
    }
    final body = utf8.decode(bytes, allowMalformed: true);
    final stream = firstStreamOfPlaylist(
      body,
      response.request?.url ?? playlist,
    );
    if (stream == null) {
      throw const FormatException('The playlist names no stream');
    }
    return stream;
  }

  void dispose() {
    final client = _client;
    _client = null;
    if (client != null) closeQuietly(client);
  }
}
