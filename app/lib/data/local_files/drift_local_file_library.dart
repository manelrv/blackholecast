import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:drift/drift.dart';

import '../../domain/local_files.dart';
import '../app_storage.dart';
import '../database/app_database.dart';

/// Name of the folder of the copies inside the app data directory.
const localFilesDirectoryName = 'my_files';

/// The audio extensions that are imported, with the MIME type each plays as.
/// Both the name and the content must be audio: the tag parser has to
/// recognize the content (it does not look at the name).
const _mimeByExtension = {
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'm4b': 'audio/mp4',
  'mp4': 'audio/mp4',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/opus',
  'wav': 'audio/wav',
  'aif': 'audio/aiff',
  'aiff': 'audio/aiff',
  'webm': 'audio/webm',
};

/// [LocalFileLibrary] over the `local_files` table, with the copies in
/// `<app data>/my_files/`, named `<id>.<extension>` and `<id>.cover.<ext>`
/// (only these bare names are stored: the container path can change between
/// launches on iOS). The listening state of a file is kept in `episode_states`
/// under [localFilesFeedUrl] and its id, like any episode's.
///
/// Tags and the cover are read with `audio_metadata_reader` (pure Dart), in
/// a separate isolate: a cover can be several MB.
class DriftLocalFileLibrary implements LocalFileLibrary {
  DriftLocalFileLibrary(
    this._db, {
    Future<Directory> Function()? directory,
    DateTime Function()? clock,
    Random? random,
  }) : _directory = directory ?? _defaultDirectory,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final AppDatabase _db;
  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;
  final Random _random;

  /// Names of the files an import is writing: [removeStrays] leaves them.
  final _inFlight = <String>{};

  static Future<Directory> _defaultDirectory() async => Directory(
    '${(await appDataDirectory()).path}${Platform.pathSeparator}'
    '$localFilesDirectoryName',
  );

  Future<List<LocalFile>> _files(List<LocalFileRow> rows) async {
    final dir = (await _directory()).path;
    return [
      for (final row in rows)
        LocalFile(
          id: row.id,
          title: row.title,
          renamedTitle: row.renamedTitle,
          artist: row.artist,
          album: row.album,
          duration: row.durationMs == null
              ? null
              : Duration(milliseconds: row.durationMs!),
          path: '$dir${Platform.pathSeparator}${row.fileName}',
          coverPath: row.coverFileName == null
              ? null
              : '$dir${Platform.pathSeparator}${row.coverFileName}',
          originalName: row.originalName,
          sizeBytes: row.sizeBytes,
          mimeType: row.mimeType,
          addedAt: row.addedAt,
        ),
    ];
  }

  @override
  Stream<List<LocalFile>> watchAll() =>
      (_db.select(_db.localFiles)..orderBy([
            (f) => OrderingTerm.desc(f.addedAt),
            (f) => OrderingTerm.asc(f.id),
          ]))
          .watch()
          .asyncMap(_files);

  @override
  Stream<int> watchTotalBytes() => _db
      .select(_db.localFiles)
      .watch()
      .map((rows) => rows.fold<int>(0, (sum, r) => sum + r.sizeBytes));

  @override
  Future<LocalFile?> get(String id) async {
    final row = await (_db.select(
      _db.localFiles,
    )..where((f) => f.id.equals(id))).getSingleOrNull();
    return row == null ? null : (await _files([row])).single;
  }

  @override
  Future<LocalFile> import(String sourcePath, {String? originalName}) async {
    final name = _baseName(originalName ?? sourcePath);
    final extension = _extensionOf(name);
    final mime = extension == null ? null : _mimeByExtension[extension];
    if (extension == null || mime == null) {
      throw LocalFileImportException(
        LocalFileImportFailure.unsupported,
        'unknown extension',
      );
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const LocalFileImportException(
        LocalFileImportFailure.unreadable,
        'missing',
      );
    }
    // Read before anything is copied: a file that is not audio costs nothing.
    final _Tags tags;
    try {
      tags = await Isolate.run(() => _readTags(sourcePath));
    } on FileSystemException catch (e) {
      throw LocalFileImportException(
        LocalFileImportFailure.unreadable,
        e.message,
      );
    }
    if (tags.unsupported) {
      throw const LocalFileImportException(
        LocalFileImportFailure.unsupported,
        'not audio',
      );
    }

    final dir = await _directory();
    final id = _newId();
    final fileName = '$id.$extension';
    final coverExtension = _coverExtension(tags.coverMime);
    final coverName = tags.cover == null ? null : '$id.cover.$coverExtension';
    _inFlight.addAll([fileName, ?coverName]);
    final copy = File('${dir.path}${Platform.pathSeparator}$fileName');
    try {
      await dir.create(recursive: true);
      await source.copy(copy.path);
      final size = await copy.length();
      if (coverName != null) {
        await File('${dir.path}${Platform.pathSeparator}$coverName')
            .writeAsBytes(tags.cover!, flush: true);
      }
      final row = LocalFilesCompanion.insert(
        id: id,
        title: _clean(tags.title) ?? _stem(name),
        artist: Value(_clean(tags.artist)),
        album: Value(_clean(tags.album)),
        durationMs: Value(tags.durationMs),
        fileName: fileName,
        coverFileName: Value(coverName),
        originalName: name,
        sizeBytes: size,
        mimeType: mime,
        addedAt: _clock().toUtc(),
      );
      await _db.into(_db.localFiles).insert(row);
    } catch (e) {
      await _unlink([fileName, ?coverName], dir);
      if (e is FileSystemException) {
        throw LocalFileImportException(
          LocalFileImportFailure.unreadable,
          e.message,
        );
      }
      rethrow;
    } finally {
      _inFlight.removeAll([fileName, ?coverName]);
    }
    return (await get(id))!;
  }

  @override
  Future<void> delete(String id) async {
    final row = await (_db.select(
      _db.localFiles,
    )..where((f) => f.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    final key = localFilesFeedUrlText;
    // The row goes with its listening state in one transaction. Nothing here
    // is synced, so no tombstone or outbox entry is written (S4).
    await _db.transaction(() async {
      await (_db.delete(_db.localFiles)..where((f) => f.id.equals(id))).go();
      await (_db.delete(
        _db.episodeStates,
      )..where((s) => s.feedUrl.equals(key) & s.guid.equals(id))).go();
      await (_db.delete(
        _db.listeningHistory,
      )..where((h) => h.feedUrl.equals(key) & h.guid.equals(id))).go();
      await (_db.delete(
        _db.episodeArchive,
      )..where((a) => a.feedUrl.equals(key) & a.guid.equals(id))).go();
    });
    await _unlink([row.fileName, ?row.coverFileName], await _directory());
  }

  @override
  Future<void> removeStrays() async {
    final dir = await _directory();
    if (!await dir.exists()) return;
    final claimed = <String>{
      for (final row in await _db.select(_db.localFiles).get()) ...[
        row.fileName,
        ?row.coverFileName,
      ],
    };
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _baseName(entity.path);
      if (claimed.contains(name) || _inFlight.contains(name)) continue;
      try {
        await entity.delete();
      } on FileSystemException {
        // Tried again at the next start.
      }
    }
  }

  /// Unlinks the named files of [dir]; one that is already gone or cannot be
  /// removed is left (the next [removeStrays] retries).
  Future<void> _unlink(List<String> names, Directory dir) async {
    for (final name in names) {
      try {
        await File('${dir.path}${Platform.pathSeparator}$name').delete();
      } on FileSystemException {
        // Already gone, or retried by removeStrays.
      }
    }
  }

  String _newId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// The last path segment, for `/` and `\` alike (a picker may give either).
String _baseName(String path) => path.split(RegExp(r'[/\\]')).last;

/// The lower-case extension without its dot, null when the name has none.
String? _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toLowerCase();
}

/// The name without its extension (the whole name when it has none).
String _stem(String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  return stem.trim().isEmpty ? name : stem.trim();
}

String? _clean(String? text) {
  final clean = text?.replaceAll('\u0000', '').trim();
  return clean == null || clean.isEmpty ? null : clean;
}

String _coverExtension(String? mime) => switch (mime?.toLowerCase()) {
  'image/png' => 'png',
  'image/jpeg' || 'image/jpg' => 'jpg',
  'image/webp' => 'webp',
  'image/gif' => 'gif',
  _ => 'img',
};

/// What the tag parser found, as plain values that cross isolates.
class _Tags {
  const _Tags({
    this.unsupported = false,
    this.title,
    this.artist,
    this.album,
    this.durationMs,
    this.cover,
    this.coverMime,
  });

  /// The content is not audio the parser knows.
  final bool unsupported;
  final String? title;
  final String? artist;
  final String? album;
  final int? durationMs;
  final Uint8List? cover;
  final String? coverMime;
}

_Tags _readTags(String path) {
  try {
    final metadata = readMetadata(File(path), getImage: true);
    final pictures = metadata.pictures;
    final cover =
        pictures
            .where((p) => p.pictureType == PictureType.coverFront)
            .firstOrNull ??
        pictures.firstOrNull;
    final duration = metadata.duration;
    return _Tags(
      title: metadata.title,
      artist: metadata.artist,
      album: metadata.album,
      durationMs: duration == null || duration <= Duration.zero
          ? null
          : duration.inMilliseconds,
      cover: cover?.bytes,
      coverMime: cover?.mimetype,
    );
  } on NoMetadataParserException {
    return const _Tags(unsupported: true);
  } on FileSystemException {
    rethrow;
  } catch (_) {
    // A recognised file whose tags are damaged: the name still titles it.
    return const _Tags();
  }
}
