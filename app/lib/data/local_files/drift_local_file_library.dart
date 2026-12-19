import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:drift/drift.dart';

import '../../domain/local_files.dart';
import '../app_storage.dart';
import '../database/app_database.dart';
import '../transcripts/generated_transcript_store.dart';
import '../../domain/ivoox_id.dart';
import 'ivoox_match.dart';

/// Name of the folder of the copies inside the app data directory.
const localFilesDirectoryName = 'my_files';

/// The folder of the copies: `<app data>/my_files`.
Future<Directory> defaultLocalFilesDirectory() async => Directory(
  '${(await appDataDirectory()).path}${Platform.pathSeparator}'
  '$localFilesDirectoryName',
);

/// The file of a `local_files` [row], its copy and cover under [directory]
/// (the path of the folder of the copies).
LocalFile localFileFromRow(LocalFileRow row, String directory) => LocalFile(
  id: row.id,
  title: row.title,
  renamedTitle: row.renamedTitle,
  artist: row.artist,
  album: row.album,
  duration: row.durationMs == null
      ? null
      : Duration(milliseconds: row.durationMs!),
  path: '$directory${Platform.pathSeparator}${row.fileName}',
  coverPath: !isGeneratedCoverName(row.coverFileName)
      ? null
      : '$directory${Platform.pathSeparator}${row.coverFileName}',
  coverUrl: remoteCoverUri(row.coverFileName),
  titleFinal: row.titleFinal,
  originalName: row.originalName,
  sizeBytes: row.sizeBytes,
  mimeType: row.mimeType,
  addedAt: row.addedAt,
);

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
    this._transcripts,
  }) : _directory = directory ?? _defaultDirectory,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final AppDatabase _db;
  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;
  final Random _random;

  /// Where transcripts generated on this device live; a file's goes with it.
  final GeneratedTranscriptStore? _transcripts;

  /// Names of the files an import is writing: [removeStrays] leaves them.
  final _inFlight = <String>{};
  var _imports = 0;

  /// One mutex for the critical sections that decide whether a file may go:
  /// [deleteIf] runs entirely inside it and an import registers itself inside
  /// it, so none starts in the middle of a delete.
  final _mutex = _Mutex();

  /// The files a player holds (by id, counted): never deleted automatically.
  final _pins = <String, int>{};

  @override
  bool get isImporting => _imports > 0;

  /// Ids whose [deleteIf] is past its first look: no pin is granted for them.
  final _deleting = <String>{};

  @override
  bool pin(String id) {
    if (_deleting.contains(id)) return false;
    _pins[id] = (_pins[id] ?? 0) + 1;
    return true;
  }

  @override
  void unpin(String id) {
    final left = (_pins[id] ?? 0) - 1;
    if (left > 0) {
      _pins[id] = left;
    } else {
      _pins.remove(id);
    }
  }

  @override
  bool isPinned(String id) => _pins.containsKey(id);

  /// Where a copy waits between "the row is gone in the transaction" and "the
  /// transaction is committed" (see [deleteIf]).
  static const _trashName = '.pending_delete';

  static Future<Directory> _defaultDirectory() => defaultLocalFilesDirectory();

  Future<List<LocalFile>> _files(List<LocalFileRow> rows) async {
    final dir = (await _directory()).path;
    return [for (final row in rows) localFileFromRow(row, dir)];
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
  Future<void> rename(String id, String? title) {
    final text = title?.trim();
    return (_db.update(_db.localFiles)..where((f) => f.id.equals(id))).write(
      LocalFilesCompanion(
        renamedTitle: Value(text == null || text.isEmpty ? null : text),
      ),
    );
  }

  @override
  Future<LocalFile> import(
    String sourcePath, {
    String? originalName,
    Future<void> Function()? inTransaction,
    bool Function()? admit,
  }) async {
    // Registered inside the mutex: never in the middle of a delete's section.
    // The caller's fence is asked there too, after any wait for that section.
    await _mutex.run(() async {
      if (admit != null && !admit()) throw const LocalFileImportNotAdmitted();
      _imports++;
    });
    try {
      return await _import(
        sourcePath,
        originalName: originalName,
        inTransaction: inTransaction,
      );
    } finally {
      _imports--;
    }
  }

  Future<LocalFile> _import(
    String sourcePath, {
    String? originalName,
    Future<void> Function()? inTransaction,
  }) async {
    final name = _baseName(originalName ?? sourcePath);
    final extension = _extensionOf(name);
    final mime = extension == null ? null : localFileMimeByExtension[extension];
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
      tags = await Isolate.run(() => _readTags(sourcePath, extension));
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
      // S15: what the tags lack comes from a followed podcast's episode.
      final match = await findIvooxMatch(_db, name);
      final tagTitle = _clean(tags.title);
      final row = LocalFilesCompanion.insert(
        id: id,
        title: tagTitle ?? match?.title ?? localFileStem(name),
        titleFinal: Value(tagTitle != null || match?.title != null),
        artist: Value(_clean(tags.artist) ?? match?.podcast),
        album: Value(_clean(tags.album) ?? match?.podcast),
        durationMs: Value(tags.durationMs),
        fileName: fileName,
        coverFileName: Value(coverName ?? match?.cover?.toString()),
        originalName: name,
        sizeBytes: size,
        mimeType: mime,
        addedAt: _clock().toUtc(),
      );
      await _commit(row, inTransaction);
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

  /// Stores [row] and runs the caller's write in one transaction. A method of
  /// its own: the closure of `import` that runs in an isolate must not share a
  /// context with the one that needs `this`.
  Future<void> _commit(
    LocalFilesCompanion row,
    Future<void> Function()? inTransaction,
  ) => _db.transaction(() async {
    await _db.into(_db.localFiles).insert(row);
    await inTransaction?.call();
  });

  @override
  Future<void> delete(String id) async {
    final row = await (_db.select(
      _db.localFiles,
    )..where((f) => f.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    // The row goes with its listening state in one transaction. Nothing here
    // is synced, so no tombstone or outbox entry is written (S4).
    await _db.transaction(() => _deleteRows(id));
    // Best effort, like the copy: a transcript file left behind is harmless
    // (nothing lists it) and its name is derived from the deleted id.
    try {
      await _transcripts?.delete(localFilesFeedUrl, id);
    } catch (_) {}
    await _unlink([
      row.fileName,
      if (isGeneratedCoverName(row.coverFileName)) row.coverFileName!,
    ], await _directory());
  }

  @override
  Future<bool> deleteIf(
    String id,
    Future<bool> Function(LocalFile current) allowed, {
    bool Function()? stillAllowed,
  }) => _mutex.run(() async {
    if (isImporting || isPinned(id)) return false;
    final dir = await _directory();
    final trash = Directory('${dir.path}${Platform.pathSeparator}$_trashName');
    final moved = <String>[];
    try {
      final row = await _db.transaction<LocalFileRow?>(() async {
        final current = await (_db.select(
          _db.localFiles,
        )..where((f) => f.id.equals(id))).getSingleOrNull();
        if (current == null || isImporting || isPinned(id)) return null;
        final file = (await _files([current])).single;
        if (!await allowed(file)) return null;
        await _deleteRows(id);
        // Phase one: the copy (and the cover) wait in the trash folder, still
        // whole. Nothing is unlinked before the commit.
        await trash.create(recursive: true);
        for (final name in [
          current.fileName,
          if (isGeneratedCoverName(current.coverFileName))
            current.coverFileName!,
        ]) {
          try {
            await File('${dir.path}${Platform.pathSeparator}$name')
                .rename('${trash.path}${Platform.pathSeparator}$name');
            moved.add(name);
          } on FileSystemException {
            // Already gone is fine; a copy that is still there but cannot be
            // moved cancels the whole step.
            final left = await FileSystemEntity.type(
              '${dir.path}${Platform.pathSeparator}$name',
              followLinks: false,
            );
            if (left != FileSystemEntityType.notFound) rethrow;
          }
        }
        // The last look, after the work and right before the commit: a player
        // that started this file meanwhile cancels it (the transaction rolls
        // back). The database cannot have changed: the transaction holds it.
        // From here until phase two ends no pin is granted: a pin that came
        // earlier is seen by the check below and cancels the step.
        _deleting.add(id);
        final stillOk = stillAllowed?.call() ?? true;
        if (isImporting || isPinned(id) || !stillOk) {
          await _restore(moved, dir, trash);
          moved.clear();
          throw const _Cancelled();
        }
        return current;
      });
      if (row == null) return false;
      // Committed: phase two.
      await _afterDelete(row, trash, moved);
      return true;
    } on _Cancelled {
      return false;
    } catch (_) {
      // The commit (or a step before it) failed: the rows are back, so are
      // the files.
      await _restore(moved, dir, trash);
      rethrow;
    } finally {
      _deleting.remove(id);
    }
  });

  /// Moves the files named in [names] from [trash] back into [dir].
  Future<void> _restore(
    List<String> names,
    Directory dir,
    Directory trash,
  ) async {
    for (final name in names) {
      try {
        await File('${trash.path}${Platform.pathSeparator}$name')
            .rename('${dir.path}${Platform.pathSeparator}$name');
      } on FileSystemException {
        // Recovered at the next start from the trash folder.
      }
    }
  }

  /// The rows of [id]: the file, its state, history, queue entry, bookmarks and
  /// transcript search rows. Inside a transaction.
  Future<void> _deleteRows(String id) async {
    final key = localFilesFeedUrlText;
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
    // Its place in the Up Next queue (the rest keeps its order) and its
    // bookmarks: for real, never a tombstone, they were never synced.
    final queued = await (_db.delete(
      _db.queueItems,
    )..where((q) => q.feedUrl.equals(key) & q.guid.equals(id))).go();
    if (queued > 0) await _db.renumberQueue();
    await (_db.delete(
      _db.bookmarks,
    )..where((b) => b.feedUrl.equals(key) & b.guid.equals(id))).go();
    // Its transcript's search rows (the lines trigger keeps the FTS table).
    for (final table in ['transcript_lines', 'transcript_indexed']) {
      await _db.customStatement(
        'DELETE FROM $table WHERE feed_url = ?1 AND guid = ?2',
        [key, id],
      );
    }
  }

  /// After the commit: the transcript file and the files of the row. Best
  /// effort, like the copy of a normal delete: a transcript file left behind is
  /// harmless (nothing lists it) and its name is derived from the deleted id.
  /// [trashed] are the names waiting in [trash] (phase two of [deleteIf]); the
  /// others are unlinked from the folder of the copies.
  Future<void> _afterDelete(
    LocalFileRow row,
    Directory trash,
    List<String> trashed,
  ) async {
    try {
      await _transcripts?.delete(localFilesFeedUrl, row.id);
    } catch (_) {}
    for (final name in trashed) {
      try {
        await File('${trash.path}${Platform.pathSeparator}$name').delete();
      } on FileSystemException {
        // Recovered at the next start: a trash file with no row is unlinked.
      }
    }
  }

  @override
  Future<void> removeStrays() async {
    final dir = await _directory();
    if (!await dir.exists()) return;
    await _mutex.run(() => _recoverPendingDeletes(dir));
    // The order is what makes this safe against an import that runs at the
    // same time: list the folder, remember the imports in flight, and only
    // then read the claims. An import that is not in flight any more at that
    // point stored its row before the claims were read; one that is in
    // flight is skipped; one that started later has files this listing
    // cannot hold.
    final listed = <File>[
      await for (final entity in dir.list(followLinks: false))
        if (entity is File) entity,
    ];
    final importing = Set<String>.of(_inFlight);
    final claimed = <String>{
      for (final row in await _db.select(_db.localFiles).get()) ...[
        row.fileName,
        ?row.coverFileName,
      ],
    };
    for (final entity in listed) {
      final name = _baseName(entity.path);
      if (claimed.contains(name) || importing.contains(name)) continue;
      try {
        await entity.delete();
      } on FileSystemException {
        // Tried again at the next start.
      }
    }
  }

  /// Files left in the trash folder by a [deleteIf] that did not finish: one
  /// whose row still exists goes back to the folder of the copies (the delete
  /// did not commit), one with no row is unlinked (it did).
  Future<void> _recoverPendingDeletes(Directory dir) async {
    final trash = Directory('${dir.path}${Platform.pathSeparator}$_trashName');
    if (!await trash.exists()) return;
    final claimed = <String>{
      for (final row in await _db.select(_db.localFiles).get()) ...[
        row.fileName,
        ?row.coverFileName,
      ],
    };
    await for (final entity in trash.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _baseName(entity.path);
      try {
        if (claimed.contains(name)) {
          await entity.rename('${dir.path}${Platform.pathSeparator}$name');
        } else {
          await entity.delete();
        }
      } on FileSystemException {
        // Tried again at the next start.
      }
    }
  }

  @override
  Future<int> completeFromFollowed() async {
    var changed = 0;
    for (final row in await _db.select(_db.localFiles).get()) {
      if (ivooxAudioId(row.originalName) == null) continue;
      // Only the file-name fallback is "missing": a title a tag gave, or an
      // earlier completion, is final. The user's own title lives in
      // `renamed_title` and is never touched.
      final untitled = !row.titleFinal;
      if (!untitled &&
          row.artist != null &&
          row.album != null &&
          row.coverFileName != null) {
        continue;
      }
      final match = await findIvooxMatch(_db, row.originalName);
      if (match == null) continue;
      if (await _fill(row, match)) changed++;
    }
    return changed;
  }

  @override
  Future<bool> completeFromLookup(String id, IvooxMatch match) async {
    final row = await (_db.select(
      _db.localFiles,
    )..where((f) => f.id.equals(id))).getSingleOrNull();
    return row != null && await _fill(row, match);
  }

  /// Gives [row] what [match] says where the row lacks it (S15, S16): the
  /// title only while it is the file-name fallback (a tag's or an earlier
  /// completion's is final, the user's own lives in `renamed_title`), the
  /// artist, album and cover only when null. True when the row changed.
  Future<bool> _fill(LocalFileRow row, IvooxMatch match) async {
    final untitled = !row.titleFinal;
    final cover = row.coverFileName == null ? match.cover : null;
    if (!untitled && row.artist != null && row.album != null && cover == null) {
      return false;
    }
    // Absent on a row that was deleted meanwhile: nothing is written.
    final n =
        await (_db.update(
          _db.localFiles,
        )..where((f) => f.id.equals(row.id))).write(
          LocalFilesCompanion(
            title: untitled ? Value(match.title) : const Value.absent(),
            titleFinal: untitled ? const Value(true) : const Value.absent(),
            artist: row.artist == null
                ? Value(match.podcast)
                : const Value.absent(),
            album: row.album == null
                ? Value(match.podcast)
                : const Value.absent(),
            coverFileName: cover == null
                ? const Value.absent()
                : Value(cover.toString()),
          ),
        );
    return n > 0;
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

/// A step of [DriftLocalFileLibrary.deleteIf] that gave up (rolls it back).
class _Cancelled implements Exception {
  const _Cancelled();
}

/// Runs one async section at a time, in the order they ask.
class _Mutex {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() section) {
    final done = Completer<void>();
    final turn = _tail;
    _tail = done.future;
    return turn.then((_) => section()).whenComplete(done.complete);
  }
}

/// The last path segment, for `/` and `\` alike (a picker may give either).
String _baseName(String path) => path.split(RegExp(r'[/\\]')).last;

/// The lower-case extension without its dot, null when the name has none.
String? _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toLowerCase();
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

/// Whether the start of [path] has the signature of the audio container
/// [extension] names. The tag parser only recognises containers (a WebP image
/// is a RIFF file like a WAV), so it is no proof of audio.
bool _hasAudioSignature(String path, String extension) {
  final file = File(path).openSync();
  try {
    final head = file.readSync(12);
    bool at(int offset, String text) =>
        head.length >= offset + text.length &&
        String.fromCharCodes(head.sublist(offset, offset + text.length)) ==
            text;
    switch (extension) {
      case 'wav':
        return at(0, 'RIFF') && at(8, 'WAVE');
      case 'aif' || 'aiff':
        return at(0, 'FORM') && (at(8, 'AIFF') || at(8, 'AIFC'));
      case 'flac':
        // Decoders skip an ID3v2 tag in front of the stream (common in the
        // wild); no other accepted container carries one as a prefix (WAV and
        // AIFF keep tags in a chunk, MP4 in `moov`, Ogg and WebM in packets).
        final tag = _id3v2Length(head);
        if (tag < 0) return false;
        file.setPositionSync(tag);
        return String.fromCharCodes(file.readSync(4)) == 'fLaC';
      case 'ogg' || 'oga' || 'opus':
        return at(0, 'OggS');
      case 'm4a' || 'm4b' || 'mp4':
        return at(4, 'ftyp');
      case 'webm':
        return head.length >= 4 &&
            head[0] == 0x1a &&
            head[1] == 0x45 &&
            head[2] == 0xdf &&
            head[3] == 0xa3;
      case 'mp3':
        final tag = _id3v2Length(head);
        return tag >= 0 && _hasMpegFrame(file, tag);
    }
    return false;
  } finally {
    file.closeSync();
  }
}

/// The length of the ID3v2 tag [head] (the first bytes of a file) starts, its
/// header, body and footer (when the footer flag is set) included; 0 when the
/// file does not start with one and -1 when it starts with `ID3` but the
/// header is malformed (too short, a size byte with its high bit set): such a
/// file is not audio, and must not be read as one that has no tag.
int _id3v2Length(List<int> head) {
  if (head.length < 3 || String.fromCharCodes(head.sublist(0, 3)) != 'ID3') {
    return 0;
  }
  if (head.length < 10 ||
      head[3] == 0xff ||
      head.sublist(6, 10).any((b) => b & 0x80 != 0)) {
    return -1;
  }
  final body = (head[6] << 21) | (head[7] << 14) | (head[8] << 7) | head[9];
  return 10 + body + (head[5] & 0x10 != 0 ? 10 : 0);
}

/// An MP3 has an MPEG audio frame header (sync bits, a layer, a bitrate and a
/// sample rate that exist), at the start or right after its ID3v2 tag.
bool _hasMpegFrame(RandomAccessFile file, int start) {
  file.setPositionSync(start);
  // A frame may follow some padding or a damaged tail of the tag.
  final window = file.readSync(64 * 1024);
  for (var i = 0; i + 3 < window.length; i++) {
    final b1 = window[i + 1];
    if (window[i] == 0xff &&
        (b1 & 0xe0) == 0xe0 &&
        (b1 >> 3) & 3 != 1 && // version 1 is reserved
        (b1 >> 1) & 3 != 0 && // layer 0 is reserved
        window[i + 2] >> 4 != 0xf && // bitrate index
        (window[i + 2] >> 2) & 3 != 3) {
      return true;
    }
  }
  return false;
}

_Tags _readTags(String path, String extension) {
  try {
    if (!_hasAudioSignature(path, extension)) {
      return const _Tags(unsupported: true);
    }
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
