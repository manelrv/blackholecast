import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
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
/// received. Whether a save keeps or replaces what is saved is decided inside
/// a per-episode critical section, with the saved file read again there, so
/// concurrent saves never overwrite each other's choice. [saveForDownload]
/// keeps a saved file only while the feed still lists it; otherwise the
/// current preferred transcript replaces it. Nothing here throws. A failure is not remembered, so a later
/// load tries again; a file with no text is neither cached nor saved.
class TranscriptsService implements EpisodeTranscripts {
  TranscriptsService({
    required this._http,
    required this._store,
    required this._deviceLanguage,
    this._credentials,
    this._cacheSize = 8,
    this._isDownloaded,
    Future<Transcript> Function(Uint8List bytes, TranscriptFormat format)?
    parse,
  }) : _parse = parse ?? _parseOffIsolate;

  final CompanionHttp _http;
  final EpisodeCompanionStore _store;
  final String Function() _deviceLanguage;
  final CredentialStore? _credentials;
  final int _cacheSize;

  /// Whether the episode is downloaded (only then a transcript is saved with
  /// it); null: not known, the store decides.
  final Future<bool> Function(Uri feedUrl, String guid)? _isDownloaded;

  /// Parses a file; by default off the UI isolate.
  final Future<Transcript> Function(Uint8List bytes, TranscriptFormat format)
  _parse;

  /// Insertion order is recency order (oldest first).
  final _cache = <String, _Entry>{};
  final _loading = <String, Future<Transcript?>>{};
  final _pending = <Future<void>>{};

  /// The tail of the save queue of each episode (see [_serialized]).
  final _saveQueues = <String, Future<void>>{};

  /// Completes when every background save is done.
  Future<void> get idle async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }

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
      final key = _key(feedUrl, episode.guid, ref.url, format);
      var replaceSaved = saved == null;
      int? unreadableFingerprint;
      if (saved != null && saved.url == ref.url && saved.format == format) {
        // The saved file beats the cache, but what was parsed from these very
        // bytes is as good as parsing them again.
        final fingerprint = _fingerprint(saved.body);
        final cached = _cache[key];
        if (cached != null && cached.fingerprint == fingerprint) {
          _remember(key, cached.transcript, fingerprint);
          return cached.transcript;
        }
        final transcript = await _parse(saved.body, format);
        if (transcript.segments.isNotEmpty) {
          _remember(key, transcript, fingerprint);
          return transcript;
        }
        replaceSaved = true;
        unreadableFingerprint = fingerprint;
      }
      final cached = _cache[key];
      if (cached != null) {
        _remember(key, cached.transcript, cached.fingerprint);
        return cached.transcript;
      }
      return await (_loading[key] ??=
          _fetch(
            feedUrl,
            episode,
            ref,
            format,
            key,
            replaceSaved: replaceSaved,
            unreadableFingerprint: unreadableFingerprint,
          ).whenComplete(() {
            // A block: returning the removed future would make it wait on itself.
            _loading.remove(key);
          }));
    } catch (_) {
      return null;
    }
  }

  void _remember(String key, Transcript transcript, int? fingerprint) {
    _cache.remove(key);
    _cache[key] = _Entry(transcript, fingerprint);
    while (_cache.length > _cacheSize) {
      _cache.remove(_cache.keys.first);
    }
  }

  Future<Transcript?> _fetch(
    Uri feedUrl,
    Episode episode,
    TranscriptRef ref,
    TranscriptFormat format,
    String key, {
    required bool replaceSaved,
    int? unreadableFingerprint,
  }) async {
    final bytes = await _download(feedUrl, ref);
    if (bytes == null) return null;
    final transcript = await _parse(bytes, format);
    if (transcript.segments.isEmpty) return transcript;
    _remember(key, transcript, null);
    // Saved in the background, and only for a downloaded episode: the answer
    // never waits for it (a streamed episode costs no copy and no round trip).
    if (replaceSaved) {
      _saveInBackground(
        feedUrl,
        episode.guid,
        ref,
        bytes,
        key,
        unreadableFingerprint,
      );
    }
    return transcript;
  }

  void _saveInBackground(
    Uri feedUrl,
    String guid,
    TranscriptRef ref,
    Uint8List bytes,
    String key,
    int? unreadableFingerprint,
  ) {
    late final Future<void> task;
    task =
        _backgroundSave(
          feedUrl,
          guid,
          ref,
          bytes,
          key,
          unreadableFingerprint,
        ).whenComplete(() {
          _pending.remove(task);
        });
    _pending.add(task);
  }

  Future<void> _backgroundSave(
    Uri feedUrl,
    String guid,
    TranscriptRef ref,
    Uint8List bytes,
    String key,
    int? unreadableFingerprint,
  ) async {
    try {
      final check = _isDownloaded;
      if (check != null && !await check(feedUrl, guid)) return;
      // Decided with the write: only an empty slot, or the very file that was
      // found to have no text, is replaced; anything else was saved since.
      final written = await _save(
        feedUrl,
        guid,
        ref,
        bytes,
        replaces: (current) =>
            current == null ||
            (unreadableFingerprint != null &&
                current.url == ref.url &&
                _fingerprint(current.body) == unreadableFingerprint),
      );
      if (!written) return;
      // What is cached now is what is saved: reopening need not parse again.
      final entry = _cache[key];
      if (entry != null && entry.fingerprint == null) {
        _cache[key] = _Entry(entry.transcript, _fingerprint(bytes));
      }
    } catch (_) {
      // Optional.
    }
  }

  @override
  Future<void> saveForDownload(Uri feedUrl, Episode episode) async {
    try {
      final ranked = rankTranscripts(
        episode.transcripts,
        deviceLanguage: _deviceLanguage(),
      );
      if (ranked.isEmpty) return;
      // A structural check (valid header, body within the cap): a body that
      // turns out to have no text is repaired when it is opened. A saved file
      // the feed no longer lists does not count: the preferred one replaces it.
      bool kept(_Saved? current) =>
          current != null &&
          ranked.any(
            (r) =>
                r.url == current.url && transcriptFormatOf(r) == current.format,
          );
      if (kept(await _readSaved(feedUrl, episode.guid))) return;
      for (final ref in ranked) {
        final bytes = await _download(feedUrl, ref);
        if (bytes == null) continue;
        final transcript = await _parse(bytes, transcriptFormatOf(ref)!);
        if (transcript.segments.isEmpty) continue;
        // Saved or refused (not downloaded): either way, done.
        await _save(
          feedUrl,
          episode.guid,
          ref,
          bytes,
          replaces: (current) => !kept(current),
        );
        return;
      }
    } catch (_) {
      // Optional: the transcript just is not available offline.
    }
  }

  @override
  Future<TranscriptRef?> savedTranscript(Uri feedUrl, Episode episode) async {
    try {
      final saved = await _readSaved(feedUrl, episode.guid);
      if (saved == null) return null;
      for (final ref in episode.transcripts) {
        if (ref.url == saved.url && transcriptFormatOf(ref) == saved.format) {
          return ref;
        }
      }
    } catch (_) {
      // None.
    }
    return null;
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

  /// Runs [body] after every earlier call for the same episode finished.
  /// Callers never throw into the queue (it only orders).
  Future<T> _serialized<T>(
    Uri feedUrl,
    String guid,
    Future<T> Function() body,
  ) {
    final key = '${normalizeFeedUrl(feedUrl)}\u0000$guid';
    final previous = _saveQueues[key] ?? Future<void>.value();
    final run = previous.then((_) => body());
    final tail = run.then<void>((_) {}, onError: (Object _) {});
    _saveQueues[key] = tail;
    tail.whenComplete(() {
      if (identical(_saveQueues[key], tail)) _saveQueues.remove(key);
    });
    return run;
  }

  /// Saves [body] as the episode's transcript when [replaces] says so about
  /// what is saved at that moment: the saved file is read again inside the
  /// episode's critical section, so the decision and the write cannot be
  /// separated by another save. False when it was kept as it was or not saved.
  Future<bool> _save(
    Uri feedUrl,
    String guid,
    TranscriptRef ref,
    Uint8List body, {
    required bool Function(_Saved? current) replaces,
  }) => _serialized(feedUrl, guid, () async {
    if (!replaces(await _readSaved(feedUrl, guid))) return false;
    return _write(feedUrl, guid, ref, body);
  });

  Future<bool> _write(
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

/// A parsed transcript in the cache; [fingerprint] says which saved bytes it
/// was parsed from (null: it came from the network and is not saved yet).
class _Entry {
  const _Entry(this.transcript, this.fingerprint);

  final Transcript transcript;
  final int? fingerprint;
}

/// A cheap identity of saved bytes: length, the first and last 512 bytes and
/// 512 bytes spread over the rest. A saved file only changes by being saved
/// again, so this is enough to tell "the same file".
int _fingerprint(Uint8List body) {
  var hash = body.length;
  final step = math.max(1, body.length ~/ 512);
  for (var i = 0; i < body.length; i += step) {
    hash = Object.hash(hash, body[i]);
  }
  for (var i = 0; i < math.min(512, body.length); i++) {
    hash = Object.hash(hash, body[i], body[body.length - 1 - i]);
  }
  return hash;
}

/// Below this size a file is parsed in place (starting an isolate costs more).
const _inlineParseBytes = 32 * 1024;

/// Parses off the UI isolate: transcripts are up to 5 MiB. The bytes travel
/// as transferable data (one copy). If the isolate cannot run, parses here.
Future<Transcript> _parseOffIsolate(
  Uint8List bytes,
  TranscriptFormat format,
) async {
  if (bytes.length < _inlineParseBytes) return parseTranscript(bytes, format);
  try {
    final data = TransferableTypedData.fromList([bytes]);
    return await Isolate.run(
      () => parseTranscript(data.materialize().asUint8List(), format),
    );
  } catch (_) {
    return parseTranscript(bytes, format);
  }
}

class _Saved {
  const _Saved(this.ref, this.format, this.body);

  final TranscriptRef ref;
  final TranscriptFormat format;
  final Uint8List body;

  Uri get url => ref.url;
}
