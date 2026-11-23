import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/credential_store.dart';
import '../../domain/episode_companions.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../chapters/companion_auth.dart';
import '../chapters/companion_http.dart';
import 'transcript_parsers.dart';

/// Finds the transcripts of an episode (S14).
///
/// [load] for one of the files the feed lists:
/// 1. what was saved with the download ([EpisodeCompanionStore]), when it is
///    that file: works offline and always beats the memory cache;
/// 2. the memory cache (the last few transcripts read while streaming);
/// 3. the file over HTTP (cap 5 MiB, 15 s, the app User-Agent). The feed's
///    login is sent only when the file is on the feed's own origin; a redirect
///    to another origin drops it. For a downloaded episode with nothing saved
///    yet the file is then saved with the download.
///
/// [saveForDownload] saves the best-ranked readable transcript (device
/// language first, then WebVTT > JSON > SubRip > HTML > text) of a downloaded
/// episode. A saved file starts with one header line (JSON: `v`, `url`,
/// `mime`) that says which of the feed's files it is, then the file as
/// received. Nothing here throws. A failure is not remembered, so a later
/// load tries again; a file with no text is neither cached nor saved.
class TranscriptsService implements EpisodeTranscripts {
  TranscriptsService({
    required this._http,
    required this._store,
    required this._deviceLanguage,
    this._credentials,
    this._cacheSize = 8,
  });

  final CompanionHttp _http;
  final EpisodeCompanionStore _store;
  final String Function() _deviceLanguage;
  final CredentialStore? _credentials;
  final int _cacheSize;

  /// Insertion order is recency order (oldest first).
  final _cache = <String, Transcript>{};
  final _loading = <String, Future<Transcript?>>{};

  /// Cache and in-flight key: the file and the way it is read (the feed can
  /// list one URL twice with different types, and a static parse of it is not
  /// a timed one).
  static String _key(
    Uri feedUrl,
    String guid,
    Uri url,
    TranscriptFormat format,
  ) => '${normalizeFeedUrl(feedUrl)}\u0000$guid\u0000$url\u0000${format.name}';

  @override
  Future<Transcript?> load(
    Uri feedUrl,
    Episode episode,
    TranscriptRef ref,
  ) async {
    try {
      final format = transcriptFormatOf(ref);
      if (format == null) return null;
      final saved = await _readSaved(feedUrl, episode.guid);
      if (saved != null && saved.url == ref.url && saved.format == format) {
        final transcript = parseTranscript(saved.body, format);
        if (transcript.segments.isNotEmpty) return transcript;
      }
      final key = _key(feedUrl, episode.guid, ref.url, format);
      final cached = _cache.remove(key);
      if (cached != null) {
        _cache[key] = cached;
        return cached;
      }
      return await (_loading[key] ??=
          _fetch(feedUrl, episode, ref, format, key, saved: saved).whenComplete(
            () {
              // A block: returning the removed future would make it wait on itself.
              _loading.remove(key);
            },
          ));
    } catch (_) {
      return null;
    }
  }

  Future<Transcript?> _fetch(
    Uri feedUrl,
    Episode episode,
    TranscriptRef ref,
    TranscriptFormat format,
    String key, {
    required _Saved? saved,
  }) async {
    final bytes = await _download(feedUrl, ref);
    if (bytes == null) return null;
    final transcript = parseTranscript(bytes, format);
    if (transcript.segments.isEmpty) return transcript;
    _cache[key] = transcript;
    while (_cache.length > _cacheSize) {
      _cache.remove(_cache.keys.first);
    }
    // Saved unless the download already has a transcript that can be read
    // (a damaged or empty one is replaced).
    if (saved == null || !_readable(saved)) {
      await _save(feedUrl, episode.guid, ref, bytes);
    }
    return transcript;
  }

  static bool _readable(_Saved saved) =>
      parseTranscript(saved.body, saved.format).segments.isNotEmpty;

  @override
  Future<void> saveForDownload(Uri feedUrl, Episode episode) async {
    try {
      final ranked = rankTranscripts(
        episode.transcripts,
        deviceLanguage: _deviceLanguage(),
      );
      if (ranked.isEmpty) return;
      final saved = await _readSaved(feedUrl, episode.guid);
      if (saved != null && _readable(saved)) return;
      for (final ref in ranked) {
        final bytes = await _download(feedUrl, ref);
        if (bytes == null) continue;
        if (parseTranscript(bytes, transcriptFormatOf(ref)!).segments.isEmpty) {
          continue;
        }
        // Saved or refused (not downloaded): either way, done.
        await _save(feedUrl, episode.guid, ref, bytes);
        return;
      }
    } catch (_) {
      // Optional: the transcript just is not available offline.
    }
  }

  Future<Uint8List?> _download(Uri feedUrl, TranscriptRef ref) async {
    final auth = await companionAuthFor(_credentials, feedUrl, ref.url);
    final response = await _http.get(
      ref.url,
      maxBytes: transcriptMaxBytes,
      auth: auth,
    );
    return response?.bytes;
  }

  Future<bool> _save(
    Uri feedUrl,
    String guid,
    TranscriptRef ref,
    Uint8List body,
  ) async {
    try {
      final header = utf8.encode(
        jsonEncode({'v': 1, 'url': ref.url.toString(), 'mime': ref.mimeType}),
      );
      if (header.length >= transcriptHeaderBytes) return false;
      final file = Uint8List(header.length + 1 + body.length)
        ..setAll(0, header)
        ..[header.length] = 0x0A
        ..setAll(header.length + 1, body);
      return await _store.saveCompanion(
        feedUrl,
        guid,
        CompanionKind.transcript,
        file,
      );
    } catch (_) {
      return false;
    }
  }

  /// The transcript saved with the download, or null when there is none or
  /// it is damaged: the header line must be complete (within
  /// [transcriptHeaderBytes]), valid JSON with `v` 1, an http(s) `url` and a
  /// `mime` that makes a readable format, and the body must be non-empty and
  /// at most [transcriptMaxBytes], whatever the store allows.
  Future<_Saved?> _readSaved(Uri feedUrl, String guid) async {
    try {
      final file = await _store.readCompanion(
        feedUrl,
        guid,
        CompanionKind.transcript,
      );
      if (file == null) return null;
      var end = -1;
      final limit = math.min(file.length, transcriptHeaderBytes);
      for (var i = 0; i < limit; i++) {
        if (file[i] == 0x0A) {
          end = i;
          break;
        }
      }
      if (end < 1) return null;
      final header = jsonDecode(utf8.decode(file.sublist(0, end)));
      if (header is! Map || header['v'] != 1) return null;
      final url = header['url'];
      final mime = header['mime'];
      if (url is! String || mime is! String) return null;
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !(uri.scheme == 'http' || uri.scheme == 'https') ||
          uri.host.isEmpty) {
        return null;
      }
      final ref = TranscriptRef(url: uri, mimeType: mime);
      final format = transcriptFormatOf(ref);
      final bodyLength = file.length - end - 1;
      if (format == null || bodyLength < 1 || bodyLength > transcriptMaxBytes) {
        return null;
      }
      return _Saved(ref, format, Uint8List.sublistView(file, end + 1));
    } catch (_) {
      return null;
    }
  }
}

class _Saved {
  const _Saved(this.ref, this.format, this.body);

  final TranscriptRef ref;
  final TranscriptFormat format;
  final Uint8List body;

  Uri get url => ref.url;
}
