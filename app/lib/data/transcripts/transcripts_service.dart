import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../../domain/credential_store.dart';
import '../../domain/episode_companions.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../../domain/transcript_index.dart';
import '../chapters/companion_auth.dart';
import '../chapters/companion_http.dart';
import '../transcription/device_log.dart';
import '../../domain/generated_transcript_sync.dart';
import 'generated_transcript_store.dart';
import 'transcript_parsers.dart';
import 'webvtt_writer.dart';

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
///
/// Search (T1 of `odd/tasks/transcripts.md`, S4): with a [TranscriptIndex] the
/// text this service holds is also indexed, never more than it already
/// fetches (same 5 MiB cap, no extra download, parsed off the UI isolate as
/// always).
///
/// - The index follows the transcript saved beside the download when there is
///   one: [saveForDownload] (and the start-up pass, which reads the saved copy
///   of a download that has no rows yet) replaces the episode's lines with it
///   (source `download`), and a sheet fetch that finishes later never
///   replaces them: what is saved is decided at the moment of the index write,
///   inside the episode's critical section.
/// - A streamed episode (nothing saved) has the lines of the file opened in
///   the sheet last (source `opened`), including when a cached file is
///   reopened. Opening another of the feed's files while one is saved changes
///   nothing.
/// - Opening the saved file marks its lines `opened` (the listener has seen
///   that text, so deleting the download keeps them).
/// - Every episode looked at is recorded with a stamp of its file
///   (`_stamp`: the parser version and a SHA-256 digest of the file's URL and a
///   fingerprint of its bytes: length plus about 1 KiB sampled over them; the
///   URL itself is never stored); a file with no lines
///   is recorded with 0 lines, so a start-up does not read it again; it is
///   tried again when the saved file changes (another URL or other bytes) or
///   the parser version is bumped.
///
/// Generated transcripts (transcripts more S4) are not companions: they live
/// in the [GeneratedTranscriptStore], outside the download's folder, so
/// deleting the download keeps them. They are indexed with source `generated`
/// (which no download deletion removes). The feed's transcript wins: while
/// the index holds the feed's lines for the episode, the generated ones are
/// not written over them, and the sheet shows the feed's file; the kept file
/// stays and is indexed again by the next [syncGenerated] if the feed's rows
/// go. A companion that earlier versions marked as generated is invisible to
/// every read here and is moved to the store by [syncGenerated].
class TranscriptsService
    implements EpisodeTranscripts, GeneratedTranscriptFiles {
  TranscriptsService({
    required this._http,
    required this._store,
    required this._deviceLanguage,
    this._credentials,
    this._cacheSize = 8,
    this._isDownloaded,
    this._index,
    this._generated,
    this._ledger,
    this._downloadedEpisodes,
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

  /// The search index of transcript lines; null: nothing is indexed.
  final TranscriptIndex? _index;

  /// Where generated transcripts are kept; null: none can be saved.
  final GeneratedTranscriptStore? _generated;

  /// Records what this device saves and deletes of the generated transcripts
  /// for sync (D35); null: nothing is recorded. The [GeneratedTranscriptFiles]
  /// methods, which a pulled transcript uses, never record.
  final GeneratedTranscriptLedger? _ledger;

  /// The downloaded episodes (feed URL, GUID), for the migration of
  /// generated transcripts that earlier versions saved beside a download;
  /// null: none to migrate.
  final Future<List<(Uri, String)>> Function()? _downloadedEpisodes;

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
          _track(
            _indexSaved(
              feedUrl,
              episode.guid,
              opened: true,
              known: cached.transcript,
              knownFingerprint: fingerprint,
            ),
          );
          return cached.transcript;
        }
        final transcript = await _parse(saved.body, format);
        if (transcript.segments.isNotEmpty) {
          _remember(key, transcript, fingerprint);
          _track(
            _indexSaved(
              feedUrl,
              episode.guid,
              opened: true,
              known: transcript,
              knownFingerprint: fingerprint,
            ),
          );
          return transcript;
        }
        replaceSaved = true;
        unreadableFingerprint = fingerprint;
      }
      final cached = _cache[key];
      if (cached != null) {
        _remember(key, cached.transcript, cached.fingerprint);
        // Another of the feed's files than the saved one never changes the
        // index; with nothing saved it is the one opened last, even when it
        // comes from the cache.
        if (saved == null) {
          _track(
            _indexOpenedFile(
              feedUrl,
              episode.guid,
              ref.url,
              cached.transcript,
              cached.fingerprint,
            ),
          );
        }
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

  void _remember(String key, Transcript transcript, int fingerprint) {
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
    final fingerprint = _fingerprint(bytes);
    _remember(key, transcript, fingerprint);
    // Saved in the background, and only for a downloaded episode: the answer
    // never waits for it (a streamed episode costs no copy and no round trip).
    // The index follows afterwards, from what is saved by then.
    if (replaceSaved) {
      _track(
        _finishFetch(
          feedUrl,
          episode.guid,
          ref,
          bytes,
          transcript,
          fingerprint,
          unreadableFingerprint,
        ),
      );
    }
    return transcript;
  }

  /// Runs [task] (which never throws) in the background, remembered by
  /// [idle].
  void _track(Future<void> task) {
    late final Future<void> tracked;
    tracked = task.whenComplete(() {
      _pending.remove(tracked);
    });
    _pending.add(tracked);
  }

  /// What follows a fetch that is to replace the saved file: the save (a
  /// downloaded episode only), then the index: the saved file's lines when it
  /// was saved, else the file opened (only when nothing is saved: see
  /// [_indexOpenedFile]).
  Future<void> _finishFetch(
    Uri feedUrl,
    String guid,
    TranscriptRef ref,
    Uint8List bytes,
    Transcript transcript,
    int fingerprint,
    int? unreadableFingerprint,
  ) async {
    final written = await _backgroundSave(
      feedUrl,
      guid,
      ref,
      bytes,
      unreadableFingerprint,
    );
    if (written) {
      await _indexSaved(
        feedUrl,
        guid,
        opened: true,
        known: transcript,
        knownFingerprint: fingerprint,
      );
    } else {
      await _indexOpenedFile(feedUrl, guid, ref.url, transcript, fingerprint);
    }
  }

  /// Makes the index hold the lines of the transcript saved beside the
  /// download (nothing when none is saved), inside the episode's critical
  /// section. [opened]: the listener opened it in the sheet. [known] is the
  /// parse of bytes with [knownFingerprint], used when they are the saved
  /// ones. The saved file's stamp equal to the recorded one: nothing is read
  /// or written (a file with no lines included), but an opened file's rows
  /// are marked as opened. Never throws.
  Future<void> _indexSaved(
    Uri feedUrl,
    String guid, {
    required bool opened,
    Transcript? known,
    int? knownFingerprint,
  }) => _serialized(feedUrl, guid, () async {
    if (_index == null) return;
    try {
      final saved = await _readSaved(feedUrl, guid);
      if (saved == null) return;
      await _indexSavedFile(
        feedUrl,
        guid,
        saved,
        opened: opened,
        known: known,
        knownFingerprint: knownFingerprint,
      );
    } catch (_) {
      // Search is optional: the transcript itself is unaffected.
    }
  });

  /// The body of [_indexSaved] for the saved file [saved] (already read),
  /// which the caller runs inside the episode's critical section. May throw.
  Future<void> _indexSavedFile(
    Uri feedUrl,
    String guid,
    _Saved saved, {
    required bool opened,
    Transcript? known,
    int? knownFingerprint,
  }) async {
    final index = _index;
    if (index == null) return;
    final fingerprint = _fingerprint(saved.body);
    final stamp = _stamp(saved.url, fingerprint);
    final entry = await index.entry(feedUrl, guid);
    if (_isCurrent(entry, stamp)) {
      if (opened && entry!.source == TranscriptSource.download) {
        await index.markOpened(feedUrl, guid);
      }
      return;
    }
    final keepOpened =
        entry != null &&
        entry.source == TranscriptSource.opened &&
        entry.stamp == _legacyStamp(saved.url, fingerprint);
    final transcript = known != null && knownFingerprint == fingerprint
        ? known
        : await _parse(saved.body, saved.format);
    await index.replace(
      feedUrl,
      guid,
      transcript,
      source: opened || keepOpened
          ? TranscriptSource.opened
          : TranscriptSource.download,
      stamp: stamp,
    );
  }

  /// Makes the index hold the lines of a file the sheet opened, when nothing
  /// is saved beside the download (a streamed episode: the file opened last
  /// wins) or when what is saved is these very bytes; any other saved file
  /// keeps the index as it is. Decided inside the episode's critical section,
  /// with the saved file read there, so a save that finished while the file
  /// was being fetched is never overwritten. Never throws.
  Future<void> _indexOpenedFile(
    Uri feedUrl,
    String guid,
    Uri url,
    Transcript transcript,
    int fingerprint,
  ) => _serialized(feedUrl, guid, () async {
    final index = _index;
    if (index == null) return;
    try {
      final saved = await _readSaved(feedUrl, guid);
      if (saved != null &&
          !(saved.url == url && _fingerprint(saved.body) == fingerprint)) {
        return;
      }
      final stamp = _stamp(url, fingerprint);
      final entry = await index.entry(feedUrl, guid);
      if (_isCurrent(entry, stamp)) {
        if (entry!.source == TranscriptSource.download) {
          await index.markOpened(feedUrl, guid);
        }
        return;
      }
      await index.replace(
        feedUrl,
        guid,
        transcript,
        source: TranscriptSource.opened,
        stamp: stamp,
      );
    } catch (_) {
      // Search is optional: the transcript itself is unaffected.
    }
  });

  /// Whether [entry] says the file with [stamp] is already indexed (or known
  /// to have no lines). A refused entry is not: the episode may be eligible
  /// now.
  bool _isCurrent(TranscriptIndexEntry? entry, String stamp) =>
      entry != null &&
      entry.stamp == stamp &&
      entry.source != TranscriptSource.refused;

  /// Saves [bytes] as the episode's transcript when the episode is
  /// downloaded and nothing is saved (or only the file that was found to have
  /// no text). True when it was written. Never throws.
  Future<bool> _backgroundSave(
    Uri feedUrl,
    String guid,
    TranscriptRef ref,
    Uint8List bytes,
    int? unreadableFingerprint,
  ) async {
    try {
      final check = _isDownloaded;
      if (check != null && !await check(feedUrl, guid)) return false;
      // Decided with the write: only an empty slot, or the very file that was
      // found to have no text, is replaced; anything else was saved since.
      return await _save(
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
    } catch (_) {
      // Optional.
      return false;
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
      // Read once, inside the episode's critical section, and the bytes
      // passed on to the index step.
      final alreadySaved = await _serialized(feedUrl, episode.guid, () async {
        final current = await _readSaved(feedUrl, episode.guid);
        if (!kept(current)) return false;
        // Saved earlier (before the index existed, or by a download that
        // finished while the app was closed): indexed once, then recognised
        // by its stamp. The common case is one cheap lookup and no parse.
        try {
          await _indexSavedFile(feedUrl, episode.guid, current!, opened: false);
        } catch (_) {
          // Search is optional.
        }
        return true;
      });
      if (alreadySaved) return;
      for (final ref in ranked) {
        final bytes = await _download(feedUrl, ref);
        if (bytes == null) continue;
        final transcript = await _parse(bytes, transcriptFormatOf(ref)!);
        if (transcript.segments.isEmpty) continue;
        // Saved or refused (not downloaded): either way, done. Only a file
        // that was saved is indexed (re-saving replaces the lines).
        final written = await _save(
          feedUrl,
          episode.guid,
          ref,
          bytes,
          replaces: (current) => !kept(current),
        );
        if (written) {
          await _indexSaved(
            feedUrl,
            episode.guid,
            opened: false,
            known: transcript,
            knownFingerprint: _fingerprint(bytes),
          );
        }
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

  @override
  Future<bool> saveGenerated(
    Uri feedUrl,
    Episode episode,
    List<TranscriptSegment> segments, {
    String? language,
    String? model,
  }) async {
    try {
      final bytes = Uint8List.fromList(utf8.encode(encodeWebVtt(segments)));
      // Recorded in the section of the file write: a delete cannot run
      // between them and leave a live row for a missing file.
      return await _keep(
        feedUrl,
        episode.guid,
        bytes,
        language,
        model,
        afterWrite: () async => await _ledger?.recordSaved(
          feedUrl,
          episode.guid,
          bytes,
          language: language,
          model: model,
        ),
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Uint8List?> read(Uri feedUrl, String guid) async =>
      _generated?.read(feedUrl, guid);

  @override
  Future<bool> write(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  }) async {
    try {
      return await _keep(feedUrl, guid, vtt, language, model);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> writeDownloaded(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    required Future<bool> Function() stillExpected,
    String? language,
    String? model,
  }) async {
    try {
      return await _keep(
        feedUrl,
        guid,
        vtt,
        language,
        model,
        guard: stillExpected,
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> delete(Uri feedUrl, String guid) => _deleteFiles(feedUrl, guid);

  /// Writes [bytes] to the store and indexes them, inside the episode's
  /// critical section; false when they are too large or have no text, or the
  /// disk refuses.
  ///
  /// [guard], asked first inside the section, says whether to write at all;
  /// [afterWrite] runs inside the same section once the file is written (the
  /// sync record of a transcript generated here).
  Future<bool> _keep(
    Uri feedUrl,
    String guid,
    Uint8List bytes,
    String? language,
    String? model, {
    Future<bool> Function()? guard,
    Future<void> Function()? afterWrite,
  }) async {
    final store = _generated;
    if (store == null || bytes.length > transcriptMaxBytes) return false;
    // What the file reads back as is what is indexed.
    final transcript = await _parse(bytes, TranscriptFormat.vtt);
    if (transcript.segments.isEmpty) return false;
    final written = await _serialized(feedUrl, guid, () async {
      if (guard != null && !await guard()) return false;
      final ok = await store.write(
        feedUrl,
        guid,
        bytes,
        language: language,
        model: model,
        stamp: _generatedStamp(bytes),
      );
      if (ok) {
        try {
          await afterWrite?.call();
        } catch (e) {
          // The transcript is on disk: it is indexed anyway, and the start-up
          // backfill records it for sync later.
          _logLedgerFailure(e);
        }
      }
      return ok;
    });
    if (!written) return false;
    await _indexGenerated(feedUrl, guid, bytes, known: transcript);
    return true;
  }

  @override
  Future<Transcript?> generatedTranscript(Uri feedUrl, Episode episode) async {
    try {
      final bytes = await _generated?.read(feedUrl, episode.guid);
      if (bytes == null) return null;
      final transcript = await _parse(bytes, TranscriptFormat.vtt);
      if (transcript.segments.isEmpty) return null;
      // Its rows are missing after an unsubscribe and a resubscribe.
      _track(_indexGenerated(feedUrl, episode.guid, bytes, known: transcript));
      return transcript;
    } catch (_) {
      return null;
    }
  }

  /// Makes the index hold the lines of the generated transcript [bytes],
  /// inside the episode's critical section (source `generated`). Does nothing
  /// when the index already has them (or refused them for the same bytes: a
  /// refresh of a subscribed feed forgets a refusal), and never writes over
  /// the lines of the feed's transcript. Never throws.
  Future<void> _indexGenerated(
    Uri feedUrl,
    String guid,
    Uint8List bytes, {
    Transcript? known,
  }) => _serialized(feedUrl, guid, () async {
    final index = _index;
    if (index == null) return;
    try {
      final stamp = _generatedStamp(bytes);
      final entry = await index.entry(feedUrl, guid);
      if (entry != null) {
        final same = entry.stamp == stamp;
        final feeds =
            entry.source == TranscriptSource.download ||
            entry.source == TranscriptSource.opened;
        // The feed's lines win; a row of the same bytes as download or
        // opened is the earlier layout of this very transcript: converted.
        if (feeds && entry.lineCount > 0 && !same) return;
        if (same &&
            (entry.source == TranscriptSource.generated ||
                entry.source == TranscriptSource.refused)) {
          return;
        }
      }
      // Deleted or replaced since [bytes] were read: those lines would
      // outlive their file.
      final current = await _generated?.read(feedUrl, guid);
      if (current == null || _fingerprint(current) != _fingerprint(bytes)) {
        return;
      }
      final transcript = known ?? await _parse(bytes, TranscriptFormat.vtt);
      await index.replace(
        feedUrl,
        guid,
        transcript,
        source: TranscriptSource.generated,
        stamp: stamp,
      );
    } catch (_) {
      // Search is optional: the file is kept.
    }
  });

  @override
  Future<void> deleteGenerated(Uri feedUrl, Episode episode) =>
      _deleteFiles(feedUrl, episode.guid, tombstone: true);

  static void _logLedgerFailure(Object error) => deviceLog(
    'Generated transcripts: ledger write failed (${error.runtimeType}).',
  );

  /// Deletes the file and the index rows inside the episode's section; with
  /// [tombstone], the sync tombstone goes in the same section, so a save
  /// cannot land between them and be tombstoned. A failed tombstone is logged
  /// and then thrown (the deletion is local only until it is recorded); the
  /// file and the index rows are gone either way.
  Future<void> _deleteFiles(
    Uri feedUrl,
    String guid, {
    bool tombstone = false,
  }) async {
    Object? ledgerError;
    StackTrace? ledgerTrace;
    try {
      await _serialized(feedUrl, guid, () async {
        try {
          await _generated?.delete(feedUrl, guid);
          try {
            await _index?.removeGenerated(feedUrl, guid);
          } catch (_) {
            // Search is optional.
          }
        } finally {
          if (tombstone) {
            try {
              await _ledger?.recordDeleted(feedUrl, guid);
            } catch (e, st) {
              _logLedgerFailure(e);
              ledgerError = e;
              ledgerTrace = st;
            }
          }
        }
      });
    } catch (_) {
      // Nothing more to do.
    }
    if (ledgerError != null) {
      Error.throwWithStackTrace(ledgerError!, ledgerTrace!);
    }
  }

  @override
  Future<void> deleteAllGenerated() async {
    final store = _generated;
    if (store == null) return;
    // The first failed tombstone: every episode is still handled, then it is
    // thrown.
    Object? ledgerError;
    StackTrace? ledgerTrace;
    try {
      // Lock order: episode section, then the store lock (taken inside
      // write/delete). The bulk delete holds only the store lock; the index
      // rows go afterwards, one episode section each.
      for (final info in await store.deleteAll()) {
        await _serialized(info.feedUrl, info.guid, () async {
          // Saved again since: its file and rows stay.
          if (await store.read(info.feedUrl, info.guid) != null) return;
          // Tombstoned in the same section: a later save stays live.
          try {
            await _ledger?.recordDeleted(info.feedUrl, info.guid);
          } catch (e, st) {
            _logLedgerFailure(e);
            ledgerError ??= e;
            ledgerTrace ??= st;
          }
          try {
            await _index?.removeGenerated(info.feedUrl, info.guid);
          } catch (_) {
            // Search is optional.
          }
        });
      }
    } catch (_) {
      // Nothing more to do.
    }
    if (ledgerError != null) {
      Error.throwWithStackTrace(ledgerError!, ledgerTrace!);
    }
  }

  @override
  Future<GeneratedTranscriptsUsage> generatedUsage() async =>
      await _generated?.usage() ??
      const GeneratedTranscriptsUsage(count: 0, bytes: 0);

  @override
  Future<void> syncGenerated() async {
    final store = _generated;
    if (store == null) return;
    try {
      // Only while legacy companions may exist: a finished scan is recorded
      // in the store's directory, so later starts read no companion.
      if (!await store.legacyMigrated() && await _migrateLegacyGenerated()) {
        await store.markLegacyMigrated();
      }
      final kept = await store.list();
      await _recordKept(store, kept);
      if (_index == null) return;
      for (final info in kept) {
        // The header's stamp is the one the index recorded: nothing to read.
        final entry = await _index.entry(info.feedUrl, info.guid);
        if (entry != null &&
            info.stamp != null &&
            entry.stamp == info.stamp &&
            (entry.source == TranscriptSource.generated ||
                entry.source == TranscriptSource.refused)) {
          continue;
        }
        final bytes = await store.read(info.feedUrl, info.guid);
        if (bytes != null) {
          await _indexGenerated(info.feedUrl, info.guid, bytes);
        }
      }
    } catch (e) {
      // Optional: tried again at the next start.
      deviceLog('Generated transcripts: sync failed (${e.runtimeType}).');
    }
  }

  /// Gives the sync metadata a row for every kept transcript that has none
  /// (made before transcripts synced, or moved from a companion): the files
  /// are read only for those. Never throws.
  Future<void> _recordKept(
    GeneratedTranscriptStore store,
    List<GeneratedTranscriptInfo> kept,
  ) async {
    final ledger = _ledger;
    if (ledger == null) return;
    try {
      final recorded = await ledger.recordedIds();
      for (final info in kept) {
        if (recorded.contains(generatedTranscriptId(info.feedUrl, info.guid))) {
          continue;
        }
        final bytes = await store.read(info.feedUrl, info.guid);
        if (bytes == null) continue;
        await ledger.recordExisting(
          info.feedUrl,
          info.guid,
          bytes,
          language: info.language,
          model: info.model,
          created: info.created,
        );
      }
    } catch (e) {
      deviceLog('Generated transcripts: recording failed (${e.runtimeType}).');
    }
  }

  /// Moves every generated transcript that earlier versions saved as the
  /// download's transcript companion into the store, then removes the old
  /// file. Once: with the old file gone there is nothing to move again; a
  /// transcript already kept for the episode is not overwritten. True when
  /// no legacy companion is left (the scan need not run again).
  Future<bool> _migrateLegacyGenerated() async {
    final downloaded = _downloadedEpisodes;
    if (downloaded == null) return false;
    var complete = true;
    for (final (feedUrl, guid) in await downloaded()) {
      final done = await _serialized(feedUrl, guid, () async {
        final legacy = await _readSaved(feedUrl, guid, legacyGenerated: true);
        if (legacy == null || !legacy.generated) return true;
        return await _moveLegacy(feedUrl, guid, legacy);
      });
      if (!done) complete = false;
    }
    return complete;
  }

  /// Moves one legacy generated companion into the store and deletes it. True
  /// when it is gone (or never was one); false when it stays: it is then the
  /// only copy and nothing may overwrite it. Runs inside the episode's
  /// critical section. Never throws.
  Future<bool> _moveLegacy(Uri feedUrl, String guid, _Saved legacy) async {
    try {
      final store = _generated;
      if (store == null || legacy.format != TranscriptFormat.vtt) return false;
      if (await store.read(feedUrl, guid) == null &&
          !await store.write(
            feedUrl,
            guid,
            legacy.body,
            stamp: _generatedStamp(legacy.body),
          )) {
        return false;
      }
      await _store.deleteCompanion(feedUrl, guid, CompanionKind.transcript);
      return true;
    } catch (e) {
      // Tried again at the next start.
      deviceLog('Generated transcripts: migration failed (${e.runtimeType}).');
      return false;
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
    // A legacy generated companion is the only copy of that transcript: it
    // is moved first, and while it stays nothing is written into its slot.
    final legacy = await _readSaved(feedUrl, guid, legacyGenerated: true);
    if (legacy != null &&
        legacy.generated &&
        !await _moveLegacy(feedUrl, guid, legacy)) {
      return false;
    }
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
  ///
  /// A file that earlier versions marked as generated is not "saved" for any
  /// reader (it is the migration's to move, [legacyGenerated]).
  Future<_Saved?> _readSaved(
    Uri feedUrl,
    String guid, {
    bool legacyGenerated = false,
  }) async {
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
      final generated = header['generated'] == true;
      if (generated && !legacyGenerated) return null;
      return _Saved(
        ref,
        format,
        Uint8List.sublistView(file, end + 1),
        generated: generated,
      );
    } catch (_) {
      return null;
    }
  }
}

/// A parsed transcript in the cache; [fingerprint] is that of the bytes it
/// was parsed from.
class _Entry {
  const _Entry(this.transcript, this.fingerprint);

  final Transcript transcript;
  final int fingerprint;
}

/// Bump when parsing or the cutting of lines changes: every file is read
/// again (the stamps differ).
const _indexVersion = 1;

/// What the index records of a file: the parser version and a SHA-256 digest
/// of its URL and bytes' fingerprint. The stamp is only compared for equality,
/// so the URL (it may carry a signed query) is never stored. Stamps of the
/// earlier format (`version|url|fingerprint`) never match: each file is
/// indexed once more.
String _stamp(Uri url, int fingerprint) =>
    '$_indexVersion|${sha256.convert(utf8.encode('$url|${fingerprint.toRadixString(16)}'))}';

/// The stamp of a generated transcript's bytes, also kept in its header so a
/// start-up can compare it without reading the transcript.
String _generatedStamp(Uint8List bytes) =>
    _stamp(generatedTranscriptUrl, _fingerprint(bytes));

/// The earlier stamp format, recomputed only to recognise an unchanged file.
String _legacyStamp(Uri url, int fingerprint) =>
    '$_indexVersion|$url|${fingerprint.toRadixString(16)}';

/// A cheap identity of a file's bytes that is the same on every run (it is
/// stored, so no `Object.hash`): FNV-1a over the length, the first and last
/// 512 bytes and 512 bytes spread over the rest. A saved file only changes
/// by being saved again, so this is enough to tell "the same file".
int _fingerprint(Uint8List body) {
  var hash = 0x811c9dc5;
  void mix(int byte) => hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
  for (var shift = 0; shift < 32; shift += 8) {
    mix((body.length >> shift) & 0xFF);
  }
  final step = math.max(1, body.length ~/ 512);
  for (var i = 0; i < body.length; i += step) {
    mix(body[i]);
  }
  for (var i = 0; i < math.min(512, body.length); i++) {
    mix(body[i]);
    mix(body[body.length - 1 - i]);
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
  const _Saved(this.ref, this.format, this.body, {this.generated = false});

  /// Marked as generated on this device (D34) by an earlier version: only the
  /// migration reads such a file.
  final bool generated;

  final TranscriptRef ref;
  final TranscriptFormat format;
  final Uint8List body;

  Uri get url => ref.url;
}
