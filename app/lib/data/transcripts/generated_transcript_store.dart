import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../downloads/download_naming.dart' show downloadKeyHash;
import '../transcription/device_storage.dart';

/// What the store knows of one kept transcript (its `.json` header plus the
/// sizes of both files).
class GeneratedTranscriptInfo {
  const GeneratedTranscriptInfo({
    required this.feedUrl,
    required this.guid,
    required this.bytes,
    this.language,
    this.model,
    this.created,
  });

  final Uri feedUrl;
  final String guid;
  final int bytes;
  final String? language;
  final String? model;
  final DateTime? created;
}

/// A minimal async mutex: [run] bodies execute one at a time, in call order.
class _Lock {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() body) {
    final result = _tail.then((_) => body());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

final _ownedName = RegExp(r'^[0-9a-f]{32}\.(vtt|json)(\.tmp)?$');
final _headerName = RegExp(r'^([0-9a-f]{32})\.json$');

/// Where transcripts generated on this device live (transcripts more S4):
/// `<directory>/<key hash>.vtt` (WebVTT as written by `encodeWebVtt`) and
/// `<key hash>.json` (`v`, `feed`, `guid`, `language`, `model`, `created`),
/// the hash being the one of the download files ([downloadKeyHash]: derived
/// from the episode alone, so the name reveals nothing). It is outside the
/// downloads' companion folder, so deleting a download never touches it. The
/// directory is excluded from iCloud and device backups like the models (iOS
/// through [DeviceStorage]; Android through the backup rules XML).
///
/// The header is written first and the transcript last, both through a
/// temporary file and a rename: a transcript is there only when its `.vtt`
/// is, and [list] reports only a `.vtt` that has a valid header. Only
/// app-owned names are ever read, written or deleted; a link in place of the
/// directory is never followed. Methods that read never throw (a failure is
/// null or empty); [write] answers false on failure.
///
/// Every mutation ([write], [delete], [deleteAll]) runs under one store
/// lock, so a bulk delete never interleaves with a save. Lock order for
/// callers: a per-episode section first, then this lock; the store never
/// calls back out while holding it, so there is no cycle.
class GeneratedTranscriptStore {
  GeneratedTranscriptStore({
    required this._directory,
    this._storage,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<Directory> Function() _directory;
  final DeviceStorage? _storage;
  final DateTime Function() _clock;
  final _lock = _Lock();

  /// Whether [path] is a real directory or not there yet (never a link or a
  /// file).
  static bool _notLinked(String path) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    return type == FileSystemEntityType.directory ||
        type == FileSystemEntityType.notFound;
  }

  Future<File?> _file(Uri feedUrl, String guid, String extension) async {
    final dir = await _directory();
    if (!_notLinked(dir.path)) return null;
    return File('${dir.path}/${downloadKeyHash(feedUrl, guid)}.$extension');
  }

  /// The WebVTT bytes kept for the episode, or null.
  Future<Uint8List?> read(Uri feedUrl, String guid) async {
    try {
      final file = await _file(feedUrl, guid, 'vtt');
      if (file == null ||
          FileSystemEntity.typeSync(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() > transcriptMaxBytes) {
        return null;
      }
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Keeps [vtt] (at most [transcriptMaxBytes]) for the episode, replacing
  /// an earlier one. False when it is too large or the disk refuses.
  Future<bool> write(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  }) async {
    if (vtt.isEmpty || vtt.length > transcriptMaxBytes) return false;
    return _lock.run(() => _write(feedUrl, guid, vtt, language, model));
  }

  Future<bool> _write(
    Uri feedUrl,
    String guid,
    Uint8List vtt,
    String? language,
    String? model,
  ) async {
    try {
      final dir = await _directory();
      if (!_notLinked(dir.path)) return false;
      await dir.create(recursive: true);
      await _storage?.excludeFromBackup(dir.path);
      final header = utf8.encode(
        jsonEncode({
          'v': 1,
          'feed': normalizeFeedUrl(feedUrl).toString(),
          'guid': guid,
          'language': ?language,
          'model': ?model,
          'created': _clock().toUtc().toIso8601String(),
        }),
      );
      final hash = downloadKeyHash(feedUrl, guid);
      await _atomic('${dir.path}/$hash.json', header);
      await _atomic('${dir.path}/$hash.vtt', vtt);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _atomic(String path, List<int> bytes) async {
    final temp = File('$path.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(path);
    } catch (_) {
      try {
        if (temp.existsSync()) temp.deleteSync();
      } on FileSystemException {
        // Swept by the next delete all.
      }
      rethrow;
    }
  }

  /// Every transcript kept: a `.vtt` with a valid header whose name is the
  /// hash of the episode the header names.
  Future<List<GeneratedTranscriptInfo>> list() async {
    final found = <GeneratedTranscriptInfo>[];
    try {
      final dir = await _directory();
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return found;
      }
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final match = _headerName.firstMatch(entity.uri.pathSegments.last);
        if (match == null) continue;
        final info = await _info(dir, match.group(1)!, entity);
        if (info != null) found.add(info);
      }
    } catch (_) {
      // What could be read is returned.
    }
    return found;
  }

  Future<GeneratedTranscriptInfo?> _info(
    Directory dir,
    String hash,
    File header,
  ) async {
    try {
      if (await header.length() > 4096) return null;
      final meta = jsonDecode(await header.readAsString());
      if (meta is! Map || meta['v'] != 1) return null;
      final feed = meta['feed'];
      final guid = meta['guid'];
      if (feed is! String || guid is! String) return null;
      final feedUrl = Uri.tryParse(feed);
      if (feedUrl == null ||
          !(feedUrl.scheme == 'http' || feedUrl.scheme == 'https') ||
          feedUrl.host.isEmpty ||
          downloadKeyHash(feedUrl, guid) != hash) {
        return null;
      }
      final vtt = File('${dir.path}/$hash.vtt');
      if (FileSystemEntity.typeSync(vtt.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final language = meta['language'];
      final model = meta['model'];
      final created = meta['created'];
      return GeneratedTranscriptInfo(
        feedUrl: feedUrl,
        guid: guid,
        bytes: await vtt.length() + await header.length(),
        language: language is String ? language : null,
        model: model is String ? model : null,
        created: created is String ? DateTime.tryParse(created) : null,
      );
    } catch (_) {
      return null;
    }
  }

  /// How many transcripts are kept and the bytes of their files.
  Future<GeneratedTranscriptsUsage> usage() async {
    final all = await list();
    return GeneratedTranscriptsUsage(
      count: all.length,
      bytes: all.fold<int>(0, (sum, i) => sum + i.bytes),
    );
  }

  /// Removes the files of one episode. Nothing if there are none.
  Future<void> delete(Uri feedUrl, String guid) =>
      _lock.run(() => _delete(feedUrl, guid));

  Future<void> _delete(Uri feedUrl, String guid) async {
    for (final extension in const ['vtt', 'json']) {
      try {
        final file = await _file(feedUrl, guid, extension);
        if (file == null) continue;
        for (final target in [file, File('${file.path}.tmp')]) {
          if (FileSystemEntity.typeSync(target.path, followLinks: false) ==
              FileSystemEntityType.file) {
            await target.delete();
          }
        }
      } catch (_) {
        // Best effort.
      }
    }
  }

  /// Removes every transcript and every other app-owned file (orphan
  /// headers, stray `.vtt`, temporary files) in one step no save can
  /// interleave with. Answers the transcripts that were kept at that moment,
  /// so the caller can forget them elsewhere.
  Future<List<GeneratedTranscriptInfo>> deleteAll() => _lock.run(() async {
    final removed = await list();
    try {
      final dir = await _directory();
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return removed;
      }
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File ||
            !_ownedName.hasMatch(entity.uri.pathSegments.last)) {
          continue;
        }
        try {
          await entity.delete();
        } on FileSystemException {
          // Best effort.
        }
      }
    } catch (_) {
      // Nothing more to remove.
    }
    return removed;
  });
}
