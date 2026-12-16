/// Reads and checks a data export ZIP before anything is written (T2 of
/// `odd/tasks/data-export.md`).
///
/// [readDataArchive] is pure and synchronous (the importer runs it on a
/// short-lived isolate): it validates the whole archive and answers the items
/// in the sync wire format (`SyncChanges` JSON), so the merge is the sync
/// merge, plus the transcript files, staged in a scratch directory the caller
/// owns. It writes nothing else; every refusal is a [DataImportException].
///
/// Guards: the archive, the entry count, each entry and the total of the
/// declared sizes are bounded before any entry is inflated (and the ZIP
/// reader never inflates past an entry's declared size); entry names are
/// checked for paths that could leave the archive, though no entry name is
/// ever used as a path (staged files get generated names).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;

import '../../domain/data_export.dart' show exportFormatVersion;
import '../../domain/data_import.dart';
import '../../domain/generated_transcript_sync.dart' show generatedTranscriptId;
import '../../domain/transcript.dart' show TranscriptFormat, transcriptMaxBytes;
import '../api/generated/exports.dart';
import '../database/sync_keys.dart';
import 'export_documents.dart' show redactedGuidPrefix;
import '../sync/sync_engine.dart' show SyncEngine;
import '../transcripts/transcript_parsers.dart' show parseTranscript;

/// The bounds on an archive (zip bomb guard). The defaults are far above any
/// real export; tests use small ones.
class DataImportLimits {
  const DataImportLimits({
    this.archiveBytes = dataImportMaxArchiveBytes,
    this.entries = 50000,
    this.documentBytes = 64 * 1024 * 1024,
    this.transcriptBytes = transcriptMaxBytes,
    this.totalBytes = 1024 * 1024 * 1024,
  });

  /// The archive as a file (compressed).
  final int archiveBytes;

  /// Entries: an export has about a dozen, plus one per transcript.
  final int entries;

  /// One JSON, README or OPML entry, uncompressed.
  final int documentBytes;

  /// One transcript entry, uncompressed.
  final int transcriptBytes;

  /// The sum of the declared uncompressed sizes of all entries.
  final int totalBytes;
}

const _jsonFiles = [
  'subscriptions.json',
  'episodes.json',
  'history.json',
  'stats.json',
  'bookmarks.json',
  'queue.json',
  'lists.json',
  'folders.json',
  'settings.json',
  'transcripts/index.json',
];

/// Files an archive may lack (older exports): without one, nothing of its kind
/// is merged.
const _optionalJsonFiles = ['radio.json'];

final _transcriptFile = RegExp(r'^transcripts/[0-9a-f]{64}\.vtt$');
final _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// A transcript file that passed its checks, staged at [path].
class StagedTranscript {
  const StagedTranscript(this.id, this.path);

  /// The generated transcript id (`generatedTranscriptId`).
  final String id;
  final String path;
}

/// What a valid archive holds: the items as `SyncChanges` JSON and the staged
/// transcript files.
class ReadArchive {
  const ReadArchive(
    this.changes,
    this.transcripts,
    this.archiveSha256,
    this.notImportable,
  );

  /// Items skipped because their identifier was removed by the export (it
  /// started with `redacted:`), by sync kind: they are not in [changes].
  final Map<String, int> notImportable;

  /// The lower-case hex SHA-256 of the archive file: its identity.
  final String archiveSha256;

  final Map<String, Object?> changes;
  final List<StagedTranscript> transcripts;
}

/// Validates [bytes] and returns its content; staged transcript files go in
/// [stagingPath] (an existing directory). Throws [DataImportException].
ReadArchive readDataArchive(
  Uint8List bytes,
  String stagingPath, [
  DataImportLimits limits = const DataImportLimits(),
]) {
  if (bytes.length > limits.archiveBytes) {
    throw const DataImportException(DataImportFailure.tooLarge);
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, throwOnError: true);
  } catch (_) {
    throw const DataImportException(DataImportFailure.unreadable);
  }
  if (archive.length > limits.entries) {
    throw const DataImportException(DataImportFailure.tooLarge);
  }

  // Names and sizes first, before any entry is inflated.
  final files = <String, ArchiveFile>{};
  var total = 0;
  for (final entry in archive) {
    final name = entry.name;
    if (!_safeName(name) || entry.isSymbolicLink || entry.isHardLink) {
      throw const DataImportException(DataImportFailure.unsafePath);
    }
    if (!entry.isFile) {
      // The only directory entry a ZIP tool may add for this layout; any
      // other would sit outside the guards and the namespace check below.
      if (name != 'transcripts/') {
        throw DataImportException(DataImportFailure.malformed, name);
      }
      continue;
    }
    final limit = _transcriptFile.hasMatch(name)
        ? limits.transcriptBytes
        : limits.documentBytes;
    total += entry.size;
    if (entry.size < 0 || entry.size > limit || total > limits.totalBytes) {
      throw const DataImportException(DataImportFailure.tooLarge);
    }
    files[name] = entry;
  }

  final budget = _Budget(limits.totalBytes);

  // Is it ours?
  if (!files.containsKey('README.md') || !_jsonFiles.any(files.containsKey)) {
    throw const DataImportException(DataImportFailure.notAnExport);
  }
  // Every file entry is inflated and checked (declared size, CRC32, the
  // counted limits), the ones the import never reads included: nothing in an
  // accepted archive is unverified. Transcript files wait on disk, in the
  // scratch directory, for the index to claim them.
  final contents = <String, Uint8List>{};
  final vttPaths = <String, String>{};
  for (final MapEntry(key: name, value: entry) in files.entries) {
    final bytes = _read(entry, budget);
    if (_transcriptFile.hasMatch(name)) {
      final path = '$stagingPath/entry-${vttPaths.length}.vtt';
      File(path).writeAsBytesSync(bytes, flush: true);
      vttPaths[name] = path;
    } else if (name.startsWith('transcripts/') &&
        name != 'transcripts/index.json') {
      // Only `<id>.vtt` and the index live there.
      throw DataImportException(DataImportFailure.malformed, name);
    } else if (_jsonFiles.contains(name) || _optionalJsonFiles.contains(name)) {
      contents[name] = bytes;
    }
  }
  final documents = <String, Map<String, Object?>>{};
  for (final name in _jsonFiles) {
    final bytes = contents[name];
    if (bytes == null) {
      throw DataImportException(DataImportFailure.malformed, name);
    }
    documents[name] = _parseDocument(name, bytes);
  }
  for (final name in _optionalJsonFiles) {
    final bytes = contents[name];
    if (bytes != null) documents[name] = _parseDocument(name, bytes);
  }
  // Versions before shapes: a newer file may well have a shape this reader
  // does not know.
  for (final name in documents.keys) {
    final version = documents[name]!['formatVersion'];
    if (version is! int || version < 1) {
      throw DataImportException(DataImportFailure.malformed, name);
    }
    if (version > exportFormatVersion) {
      throw DataImportException(DataImportFailure.unsupportedVersion, name);
    }
  }

  final skipped = <String, int>{};
  final r = _Items(skipped);
  final changes = <String, Object?>{
    'subscriptions': r.list(
      'subscriptions.json',
      documents['subscriptions.json']!,
      'subscriptions',
      (i) => {
        'feed_url': i.str('feedUrl'),
        'title': i.str('title'),
        'added_at': i.time('addedAt'),
        'removed': i.boolean('removed'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncSubscription.fromJson,
    ),
    ..._episodes(r, documents['episodes.json']!, skipped),
    'history': r.list(
      'history.json',
      documents['history.json']!,
      'history',
      (i) => {
        'feed_url': i.str('feedUrl'),
        'guid': i.str('guid'),
        'listened_at': i.time('listenedAt'),
        'episode_title': i.str('episodeTitle'),
        'podcast_title': i.str('podcastTitle'),
        'image_url': i.str('imageUrl'),
        // A removed entry is scrubbed locally (no enclosure); the sync item
        // still carries a URL there, as the engine sends it: the feed URL.
        'enclosure_url': i.boolean('removed') && i.str('enclosureUrl').isEmpty
            ? i.str('feedUrl')
            : i.str('enclosureUrl'),
        'duration_ms': i.integer('durationMs'),
        'published_at': i.timeOrNull('publishedAt'),
        'removed': i.boolean('removed'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncHistory.fromJson,
      kind: SyncKind.history,
    ),
    'listening_stats': r.list(
      'stats.json',
      documents['stats.json']!,
      'stats',
      (i) => {
        'day': i.str('day'),
        'feed_url': i.str('feedUrl'),
        'device_id': i.str('deviceId'),
        'listened_ms': i.integer('listenedMs'),
        'speed_saved_ms': i.integer('speedSavedMs'),
        'skip_saved_ms': i.integer('skipSavedMs'),
        'trim_saved_ms': i.integer('trimSavedMs', fallback: 0),
        'updated_at': i.time('updatedAt'),
      },
      SyncListeningStat.fromJson,
    ),
    'bookmark': r.list(
      'bookmarks.json',
      documents['bookmarks.json']!,
      'bookmarks',
      (i) => {
        'id': i.str('id'),
        'feed_url': i.str('feedUrl'),
        'guid': i.str('guid'),
        'position_ms': i.integer('positionMs'),
        'note': i.str('note'),
        'created_at': i.time('createdAt'),
        'removed': i.boolean('removed'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncBookmark.fromJson,
      kind: SyncKind.bookmark,
    ),
    ..._queue(r, documents['queue.json']!, skipped),
    'smart_list': r.list(
      'lists.json',
      documents['lists.json']!,
      'lists',
      (i) => {
        'id': i.str('id'),
        'name': i.str('name'),
        'colour': i.str('colour'),
        'definition': i.object('definition'),
        'removed': i.boolean('removed'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncSmartList.fromJson,
    ),
    'folder': r.list(
      'folders.json',
      documents['folders.json']!,
      'folders',
      (i) => {
        'id': i.str('id'),
        'name': i.str('name'),
        'colour': i.str('colour'),
        'icon': i.str('icon'),
        'position': i.integer('position'),
        'removed': i.boolean('removed'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncFolder.fromJson,
    ),
    'podcast_folder': r.list(
      'folders.json',
      documents['folders.json']!,
      'podcastFolders',
      (i) => {
        'feed_url': i.str('feedUrl'),
        'folder_id': i.strOrNull('folderId'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncPodcastFolder.fromJson,
    ),
    'settings': r.list(
      'settings.json',
      documents['settings.json']!,
      'settings',
      (i) {
        final key = i.str('key');
        final stamp = i.timeOrNull('updatedAt');
        // A key this build does not sync (a newer app's), or a value the user
        // never set (no stamp): nothing to merge.
        if (!SyncedSettings.keys.contains(key) || stamp == null) return null;
        final value = SyncEngine.typedSetting(key, i.str('value'));
        if (value == null) throw i.bad();
        return {
          'key': key,
          'value': value,
          'updated_at': stamp,
          'device_id': i.str('deviceId'),
        };
      },
      SyncSetting.fromJson,
    ),
    'podcast_settings': r.list(
      'settings.json',
      documents['settings.json']!,
      'podcastSettings',
      (i) => {
        'feed_url': i.str('feedUrl'),
        'speed': i.numberOrNull('speed'),
        'skip_intro_seconds': i.integer('skipIntroSeconds'),
        'skip_outro_seconds': i.integer('skipOutroSeconds'),
        'trim_level': i.strOrNull('trimLevel'),
        'voice_boost': i.booleanOrNull('voiceBoost'),
        'skip_sponsor_chapters': i.booleanOrNull('skipSponsorChapters'),
        'auto_transcribe': i.strOrNull('autoTranscribe'),
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      },
      SyncPodcastSettings.fromJson,
    ),
    // An archive from before D45 has no `episodeSorts`: the local orders are
    // kept.
    'episode_sort': documents['settings.json']!.containsKey('episodeSorts')
        ? r.list('settings.json', documents['settings.json']!, 'episodeSorts', (
            i,
          ) {
            // The key is required: a missing one is not "back to the
            // default" (null), it must not clear a local order.
            if (!i.map.containsKey('sort')) throw i.bad();
            return {
              'feed_url': i.str('feedUrl'),
              'sort': i.strOrNull('sort'),
              'updated_at': i.time('updatedAt'),
              'device_id': i.str('deviceId'),
            };
          }, SyncEpisodeSort.fromJson)
        : const <Map<String, Object?>>[],
    // An archive from before D52 has no `radio.json`: the local favourites
    // are kept.
    'radio_favourite': documents['radio.json'] == null
        ? const <Map<String, Object?>>[]
        : r.list(
            'radio.json',
            documents['radio.json']!,
            'radioFavourites',
            (i) => {
              'station_id': i.str('stationId'),
              'name': i.str('name'),
              'stream_url': i.str('streamUrl'),
              'favicon': i.strOrNull('favicon'),
              'country_code': i.strOrNull('countryCode'),
              'languages': i.strings('languages'),
              'hls': i.boolean('hls'),
              'position': i.integer('position'),
              'removed': i.boolean('removed'),
              'updated_at': i.time('updatedAt'),
              'device_id': i.str('deviceId'),
            },
            SyncRadioFavourite.fromJson,
          ),
  };

  // Transcripts: each indexed file is read, checked and staged.
  final staged = <StagedTranscript>[];
  final seen = <String>{};
  final generated = r.list(
    'transcripts/index.json',
    documents['transcripts/index.json']!,
    'transcripts',
    (i) {
      final file = i.str('file');
      final feedUrl = i.str('feedUrl');
      final guid = i.str('guid');
      final uri = Uri.tryParse(feedUrl);
      final id = _transcriptFile.hasMatch(file)
          ? file.substring('transcripts/'.length, file.length - '.vtt'.length)
          : null;
      final path = vttPaths[file];
      if (id == null ||
          path == null ||
          uri == null ||
          !uri.hasScheme ||
          id != generatedTranscriptId(uri, guid) ||
          !seen.add(id)) {
        throw i.bad();
      }
      final expected = i.str('sha256');
      final size = i.integer('size');
      if (!_hex64.hasMatch(expected) || size < 0) throw i.bad();
      final vtt = File(path).readAsBytesSync();
      if (sha256.convert(vtt).toString() != expected) {
        throw DataImportException(DataImportFailure.checksumMismatch, file);
      }
      if (vtt.length != size ||
          vtt.isEmpty ||
          parseTranscript(vtt, TranscriptFormat.vtt).segments.isEmpty) {
        throw i.bad();
      }
      // Verified like any other; one the export removed the identifier of
      // is not staged (it is skipped below, once its metadata is checked).
      if (!guid.startsWith(redactedGuidPrefix)) {
        staged.add(StagedTranscript(id, path));
      }
      return {
        'id': id,
        'feed_url': feedUrl,
        'guid': guid,
        'language': i.str('language'),
        'model': i.str('model'),
        'size': size,
        'sha256': expected,
        'created_at': i.time('createdAt'),
        'removed': false,
        'updated_at': i.time('updatedAt'),
        'device_id': i.str('deviceId'),
      };
    },
    SyncGeneratedTranscript.fromJson,
    kind: SyncKind.generatedTranscript,
  );
  changes['generated_transcript'] = generated;
  // A transcript file nothing in the index claims is not part of an export.
  for (final name in vttPaths.keys) {
    final id = name.substring(
      'transcripts/'.length,
      name.length - '.vtt'.length,
    );
    if (!seen.contains(id)) {
      throw DataImportException(DataImportFailure.malformed, name);
    }
  }
  return ReadArchive(
    changes,
    staged,
    sha256.convert(bytes).toString(),
    skipped,
  );
}

Map<String, Object?> _episodes(
  _Items r,
  Map<String, Object?> doc,
  Map<String, int> skipped,
) {
  final states = <Map<String, Object?>>[];
  final archives = <Map<String, Object?>>[];
  r.list('episodes.json', doc, 'episodes', (i) {
    final feedUrl = i.str('feedUrl');
    final guid = i.str('guid');
    final stamp = i.timeOrNull('updatedAt');
    final marked = guid.startsWith(redactedGuidPrefix);
    // Every item is validated in full; one whose identifier the export
    // removed is then counted under the kinds it would have been, not merged.
    void take(
      String kind,
      Map<String, Object?> item,
      Object? Function(Map<String, Object?>) parse,
    ) {
      if (!marked) {
        (kind == SyncKind.episodeState ? states : archives).add(item);
        return;
      }
      r.check('episodes.json', [item], parse);
      skipped.update(kind, (n) => n + 1, ifAbsent: () => 1);
    }

    if (stamp != null) {
      take(SyncKind.episodeState, {
        'feed_url': feedUrl,
        'guid': guid,
        'position_ms': i.integer('positionMs'),
        'played': i.boolean('played'),
        'played_at': i.timeOrNull('playedAt'),
        'updated_at': stamp,
        'device_id': i.str('deviceId'),
      }, SyncEpisodeState.fromJson);
    }
    final archived = i.booleanOrNull('archived');
    if (archived != null) {
      take(SyncKind.episodeArchive, {
        'feed_url': feedUrl,
        'guid': guid,
        'archived': archived,
        'updated_at': i.time('archivedUpdatedAt'),
        'device_id': i.str('archivedDeviceId'),
      }, SyncEpisodeArchive.fromJson);
    }
    return null;
  }, (_) => null);
  return {
    'episode_states': r.check(
      'episodes.json',
      states,
      SyncEpisodeState.fromJson,
    ),
    'episode_archive': r.check(
      'episodes.json',
      archives,
      SyncEpisodeArchive.fromJson,
    ),
  };
}

Map<String, Object?> _queue(
  _Items r,
  Map<String, Object?> doc,
  Map<String, int> skipped,
) {
  const file = 'queue.json';
  final i = _Item(file, doc);
  final stamp = i.timeOrNull('updatedAt');
  // The list is checked whether or not the queue has a stamp, and every entry
  // must be one the merge would keep: it replaces the whole local queue, so a
  // dropped entry would silently shorten it.
  final seen = <(String, String)>{};
  final entries = r.list(
    file,
    doc,
    'items',
    (e) {
      final feedUrl = e.str('feedUrl');
      final guid = e.str('guid');
      if (SyncEngine.normalizedFeed(feedUrl) != feedUrl ||
          guid.isEmpty ||
          !seen.add((feedUrl, guid))) {
        throw e.bad();
      }
      return {
        'position': e.integer('position'),
        'feed_url': feedUrl,
        'guid': guid,
        // The documented entry shape: validated, though the merge ignores it.
        'added_at': e.time('addedAt'),
      };
    },
    // Every entry decodes with the wire model, marked or not.
    (e) =>
        SyncQueueEntry.fromJson({'feed_url': e['feed_url'], 'guid': e['guid']}),
  );
  if (stamp != null) {
    entries.sort(
      (a, b) => (a['position'] as int).compareTo(b['position'] as int),
    );
  }
  final queue = {
    'items': [
      for (final e in entries) {'feed_url': e['feed_url'], 'guid': e['guid']},
    ],
    'updated_at': stamp,
    'device_id': stamp == null ? null : i.str('deviceId'),
  };
  if (stamp != null) {
    try {
      SyncQueue.fromJson(queue);
    } catch (_) {
      throw const DataImportException(DataImportFailure.malformed, file);
    }
  }
  // A queue holding an entry whose identifier the export removed
  // (`redacted:`) is not merged at all: it replaces the whole local queue, so
  // merging it without that entry would silently shorten it. Every entry of
  // it counts as not importable. A queue without one keeps the sync rule
  // (whole list, newest stamp wins); an unstamped queue is never merged.
  if (entries.any(
    (e) => (e['guid'] as String).startsWith(redactedGuidPrefix),
  )) {
    skipped.update(
      SyncKind.queue,
      (n) => n + entries.length,
      ifAbsent: () => entries.length,
    );
    return {};
  }
  if (stamp == null) return {};
  return {'queue': queue};
}

/// Limits the stamps the merge compares (`updated_at` of every item and of
/// the queue) to [latest], in place; an earlier stamp is untouched. Answers
/// whether any stamp was lowered. See `ArchiveDataImporter` for where the
/// bound comes from.
bool clampStamps(Map<String, Object?> changes, int latest) {
  var clamped = false;
  void clamp(Map<Object?, Object?> item) {
    final at = item['updated_at'];
    if (at is int && at > latest) {
      item['updated_at'] = latest;
      clamped = true;
    }
  }

  for (final value in changes.values) {
    if (value is List) {
      for (final item in value) {
        clamp(item as Map);
      }
    } else if (value is Map) {
      clamp(value);
    }
  }
  return clamped;
}

/// Entry names that stay inside an archive: relative, `/` separated, no `.`
/// or `..` segment, no drive letter, backslash or control character.
bool _safeName(String name) {
  if (name.isEmpty || name.length > 512 || name.startsWith('/')) return false;
  if (name.contains('\\') || name.contains(':')) return false;
  if (name.runes.any((c) => c < 0x20 || c == 0x7f)) return false;
  for (final segment in name.split('/')) {
    if (segment == '..' || segment == '.') return false;
  }
  return true;
}

/// The bytes still allowed to be inflated, over the whole archive.
class _Budget {
  _Budget(this.left);

  int left;
}

/// Inflates [entry] while counting: the output may never pass the size the
/// entry declares nor what is left of [budget], and the archive package's own
/// reader is not trusted to stop it. Throws `tooLarge` as soon as a count is
/// exceeded (nothing is kept), `unreadable` for damaged data (a size or CRC
/// that does not match, an unsupported method).
Uint8List _read(ArchiveFile entry, _Budget budget) {
  final declared = entry.size;
  final out = BytesBuilder(copy: false);
  void count(List<int> chunk) {
    budget.left -= chunk.length;
    if (budget.left < 0 || out.length + chunk.length > declared) {
      throw const DataImportException(DataImportFailure.tooLarge);
    }
    out.add(chunk);
  }

  try {
    final raw = entry.rawContent?.getStream(decompress: false);
    if (raw == null) throw const FormatException('no data');
    final compressed = raw.toUint8List();
    switch (entry.compression) {
      case CompressionType.none:
        count(compressed);
      case CompressionType.deflate:
        final sink = ZLibCodec(raw: true).decoder
            .startChunkedConversion(_CountingSink(count));
        for (var i = 0; i < compressed.length; i += 16 * 1024) {
          sink.add(
            Uint8List.sublistView(
              compressed,
              i,
              i + 16 * 1024 > compressed.length
                  ? compressed.length
                  : i + 16 * 1024,
            ),
          );
        }
        sink.close();
      default:
        throw const FormatException('unsupported method');
    }
  } on DataImportException {
    rethrow;
  } catch (_) {
    throw const DataImportException(DataImportFailure.unreadable);
  }
  final bytes = out.takeBytes();
  final crc = entry.crc32;
  if (bytes.length != declared || (crc != null && getCrc32(bytes) != crc)) {
    throw const DataImportException(DataImportFailure.unreadable);
  }
  return bytes;
}

class _CountingSink extends ByteConversionSinkBase {
  _CountingSink(this._count);

  final void Function(List<int>) _count;

  @override
  void add(List<int> chunk) => _count(chunk);

  @override
  void close() {}
}

Map<String, Object?> _parseDocument(String name, Uint8List bytes) {
  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is Map<String, Object?>) return decoded;
  } catch (_) {
    // Malformed below.
  }
  throw DataImportException(DataImportFailure.malformed, name);
}

/// Reads the lists of one document into wire items.
class _Items {
  _Items(this.skipped);

  final Map<String, int> skipped;

  /// The items of [key] in [doc], each converted by [convert] (null: nothing
  /// to merge) and checked with [parse], the wire model's own decoder.
  List<Map<String, Object?>> list(
    String file,
    Map<String, Object?> doc,
    String key,
    Map<String, Object?>? Function(_Item) convert,
    Object? Function(Map<String, Object?>) parse, {
    String? kind,
  }) {
    final raw = doc[key];
    if (raw is! List) {
      throw DataImportException(DataImportFailure.malformed, file);
    }
    final out = <Map<String, Object?>>[];
    for (final element in raw) {
      if (element is! Map<String, Object?>) {
        throw DataImportException(DataImportFailure.malformed, file);
      }
      final converted = convert(_Item(file, element));
      if (converted == null) continue;
      // Every item is validated in full first...
      check(file, [converted], parse);
      // ...then one whose identifier the export removed (`redacted:`) is
      // counted under [kind] and left out, whatever the rest of its document
      // does (an unstamped queue is not merged, its marked entries still
      // count).
      final guid = converted['guid'];
      if (kind != null &&
          guid is String &&
          guid.startsWith(redactedGuidPrefix)) {
        skipped.update(kind, (n) => n + 1, ifAbsent: () => 1);
        continue;
      }
      out.add(converted);
    }
    return out;
  }

  List<Map<String, Object?>> check(
    String file,
    List<Map<String, Object?>> items,
    Object? Function(Map<String, Object?>) parse,
  ) {
    for (final item in items) {
      try {
        parse(item);
      } catch (_) {
        throw DataImportException(DataImportFailure.malformed, file);
      }
    }
    return items;
  }
}

/// One JSON object of a document, read with typed accessors that refuse a
/// missing key or a wrong type.
class _Item {
  _Item(this.file, this.map);

  final String file;
  final Map<String, Object?> map;

  DataImportException bad() =>
      DataImportException(DataImportFailure.malformed, file);

  String str(String key) {
    final v = map[key];
    if (v is! String) throw bad();
    return v;
  }

  String? strOrNull(String key) {
    final v = map[key];
    if (v != null && v is! String) throw bad();
    return v as String?;
  }

  int integer(String key, {int? fallback}) {
    final v = map[key];
    if (v == null && fallback != null) return fallback;
    if (v is! int) throw bad();
    return v;
  }

  num? numberOrNull(String key) {
    final v = map[key];
    if (v != null && v is! num) throw bad();
    return v as num?;
  }

  bool boolean(String key) {
    final v = map[key];
    if (v is! bool) throw bad();
    return v;
  }

  bool? booleanOrNull(String key) {
    final v = map[key];
    if (v != null && v is! bool) throw bad();
    return v as bool?;
  }

  List<String> strings(String key) {
    final v = map[key];
    if (v is! List || v.any((e) => e is! String)) throw bad();
    return v.cast<String>();
  }

  Map<String, Object?> object(String key) {
    final v = map[key];
    if (v is! Map<String, Object?>) throw bad();
    return v;
  }

  /// An ISO 8601 timestamp as UTC milliseconds since the epoch.
  int time(String key) => timeOrNull(key) ?? (throw bad());

  int? timeOrNull(String key) {
    final v = map[key];
    if (v == null) return null;
    final parsed = v is String ? DateTime.tryParse(v) : null;
    // The format says UTC: a time with no zone would be read as local.
    if (parsed == null || !parsed.isUtc) throw bad();
    return parsed.toUtc().millisecondsSinceEpoch;
  }
}
