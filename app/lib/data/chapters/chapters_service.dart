import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/chapter.dart';
import '../../domain/credential_store.dart';
import '../../domain/download_manager.dart' show LocalEpisodeFiles;
import '../../domain/episode_companions.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'companion_http.dart';
import 'id3_chapters_parser.dart';
import 'json_chapters_parser.dart';

/// Finds the chapters of an episode (S8). Sources, in order:
///
/// 1. What was saved with the download ([EpisodeCompanionStore]): works
///    offline.
/// 2. The episode's `podcast:chapters` JSON file over HTTP (size cap 1 MiB,
///    15 s). The feed's login is sent only when the file is on the feed's own
///    origin (same scheme, host and port); a redirect to another origin drops
///    it. For a downloaded episode the file is then saved with the download.
/// 3. The ID3 chapters of the audio: from the downloaded file, else from the
///    start of the stream with one `Range: bytes=0-1048575` request that is
///    accepted only as a `206` starting at byte 0 and used only when the
///    whole ID3 tag fits in it. The audio request never carries the feed's
///    login (the player streams without one as well).
///
/// A source that fails or has no chapters passes to the next; nothing here
/// throws. Chapters found are kept in memory for the most recent episodes;
/// "none" is not remembered, so a later load tries again. What came from the
/// audio (source 3) is only a fallback: a saved companion file always beats
/// it, so it is looked for before a cached fallback is returned, and saving a
/// companion drops the cache entry.
class ChaptersService implements EpisodeChapters {
  ChaptersService({
    required this._http,
    required this._store,
    required this._localFiles,
    this._credentials,
    this._cacheSize = 16,
  });

  /// How much of the start of a stream is asked for.
  static const id3RangeBytes = 1024 * 1024;

  /// The largest ID3 tag read from a downloaded file (chapter images can make
  /// tags big; the stream is capped at [id3RangeBytes]).
  static const maxLocalTagBytes = 16 * 1024 * 1024;

  final CompanionHttp _http;
  final EpisodeCompanionStore _store;
  final LocalEpisodeFiles _localFiles;
  final CredentialStore? _credentials;
  final int _cacheSize;

  /// Insertion order is recency order (oldest first).
  final _cache = <String, _Cached>{};
  final _loading = <String, Future<List<Chapter>>>{};

  static String _key(Uri feedUrl, String guid) =>
      '${normalizeFeedUrl(feedUrl)}\u0000$guid';

  @override
  Future<List<Chapter>> load(Uri feedUrl, Episode episode) {
    final key = _key(feedUrl, episode.guid);
    final cached = _cache.remove(key);
    if (cached != null && !cached.fallback) {
      _cache[key] = cached;
      return Future.value(cached.chapters);
    }
    return _loading[key] ??= _lookup(feedUrl, episode, cached)
        .then((found) {
          if (found.chapters.isNotEmpty) {
            _cache[key] = found;
            while (_cache.length > _cacheSize) {
              _cache.remove(_cache.keys.first);
            }
          }
          return found.chapters;
        })
        .whenComplete(() {
          // A block: returning the removed future would make it wait on itself.
          _loading.remove(key);
        });
  }

  @override
  Future<void> saveForDownload(Uri feedUrl, Episode episode) async {
    try {
      final ref = episode.chapters;
      if (ref == null) return;
      final saved = await _store.readCompanion(
        feedUrl,
        episode.guid,
        CompanionKind.chapters,
      );
      if (saved != null && parseJsonChapters(saved).isNotEmpty) return;
      final bytes = await _fetchJson(feedUrl, ref.url);
      if (bytes == null || parseJsonChapters(bytes).isEmpty) return;
      final done = await _store.saveCompanion(
        feedUrl,
        episode.guid,
        CompanionKind.chapters,
        bytes,
      );
      // What is cached may be an ID3 fallback: the saved file wins now.
      if (done) _cache.remove(_key(feedUrl, episode.guid));
    } catch (_) {
      // Optional: the chapters just are not available offline.
    }
  }

  /// The chapters saved with the download of [episode]; empty when none.
  Future<List<Chapter>> _saved(Uri feedUrl, String guid) async {
    final saved = await _store.readCompanion(
      feedUrl,
      guid,
      CompanionKind.chapters,
    );
    return saved == null ? const [] : parseJsonChapters(saved);
  }

  /// Like [_find], for a load that has an earlier fallback ([cached]): the
  /// saved file is looked for first and, when there is none, the fallback
  /// stands (no network).
  Future<_Cached> _lookup(Uri feedUrl, Episode episode, _Cached? cached) async {
    if (cached == null) return _find(feedUrl, episode);
    try {
      final saved = await _saved(feedUrl, episode.guid);
      if (saved.isNotEmpty) return _Cached(saved, fallback: false);
    } catch (_) {
      // Keep the fallback.
    }
    return cached;
  }

  Future<_Cached> _find(Uri feedUrl, Episode episode) async {
    try {
      final saved = await _saved(feedUrl, episode.guid);
      if (saved.isNotEmpty) return _Cached(saved, fallback: false);
      final ref = episode.chapters;
      if (ref != null) {
        final bytes = await _fetchJson(feedUrl, ref.url);
        final chapters = bytes == null
            ? const <Chapter>[]
            : parseJsonChapters(bytes);
        if (chapters.isNotEmpty) {
          // Saved only for a downloaded episode (the store refuses others).
          await _store.saveCompanion(
            feedUrl,
            episode.guid,
            CompanionKind.chapters,
            bytes!,
          );
          return _Cached(chapters, fallback: false);
        }
      }
      return _Cached(await _fromAudio(feedUrl, episode), fallback: true);
    } catch (_) {
      return _Cached(const [], fallback: true);
    }
  }

  Future<Uint8List?> _fetchJson(Uri feedUrl, Uri url) async {
    final auth = await _authFor(feedUrl, url);
    final response = await _http.get(
      url,
      maxBytes: CompanionKind.chapters.maxBytes,
      auth: auth,
    );
    return response?.bytes;
  }

  /// The feed's login for [url], only when [url] is on the feed's origin.
  Future<CompanionAuth?> _authFor(Uri feedUrl, Uri url) async {
    final store = _credentials;
    if (store == null) return null;
    final sameOrigin =
        url.scheme.toLowerCase() == feedUrl.scheme.toLowerCase() &&
        url.host.toLowerCase() == feedUrl.host.toLowerCase() &&
        url.port == feedUrl.port;
    if (!sameOrigin) return null;
    try {
      final login = await store.read(feedUrl);
      if (login == null) return null;
      final token = base64.encode(
        utf8.encode('${login.username}:${login.password}'),
      );
      return CompanionAuth(origin: feedUrl, header: 'Basic $token');
    } catch (_) {
      // The keychain cannot be read: ask without a login.
      return null;
    }
  }

  Future<List<Chapter>> _fromAudio(Uri feedUrl, Episode episode) async {
    final local = await _localPath(feedUrl, episode.guid);
    if (local != null) return _fromFile(local);
    return _fromStream(episode.enclosure.url);
  }

  Future<String?> _localPath(Uri feedUrl, String guid) async {
    try {
      return await _localFiles.localPath(feedUrl, guid);
    } catch (_) {
      return null;
    }
  }

  Future<List<Chapter>> _fromFile(String path) async {
    RandomAccessFile? file;
    try {
      file = await File(path).open();
      final length = id3TagLength(await file.read(10));
      if (length == null || length > maxLocalTagBytes) return const [];
      await file.setPosition(0);
      final bytes = await file.read(length);
      return bytes.length < length ? const [] : parseId3Chapters(bytes);
    } catch (_) {
      return const [];
    } finally {
      await file?.close();
    }
  }

  Future<List<Chapter>> _fromStream(Uri audio) async {
    final response = await _http.get(
      audio,
      maxBytes: id3RangeBytes,
      accept: const {206},
      range: 'bytes=0-${id3RangeBytes - 1}',
    );
    if (response == null) return const [];
    final range = response.headers['content-range'] ?? '';
    if (!RegExp(r'^bytes\s+0-\d+/', caseSensitive: false).hasMatch(range)) {
      return const [];
    }
    // parseId3Chapters gives nothing when the tag does not fit.
    return parseId3Chapters(response.bytes);
  }
}

/// Chapters in the memory cache; [fallback] ones came from the audio's ID3 tag
/// and give way to a saved companion file.
class _Cached {
  const _Cached(this.chapters, {required this.fallback});

  final List<Chapter> chapters;
  final bool fallback;
}
