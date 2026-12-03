import 'dart:ffi';
import 'dart:io';
import 'dart:io' as io show pid;

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
// ffi and sqlite3 come with drift_flutter; the move needs them directly.
import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'device_database.dart' show deviceDatabaseName;

Future<Directory>? _resolved;

/// Forgets the memoized result of [linuxDeviceDatabaseDirectory] (tests).
@visibleForTesting
void resetLinuxDeviceDatabaseDirectory() => _resolved = null;

/// The folder of the device database on Linux, moving an existing database
/// there first.
///
/// Until now the Linux file lived in the documents folder (drift's default,
/// `~/Documents/blackholecast.sqlite`), which a person sees; it belongs in the
/// app data folder (`getApplicationSupportDirectory`, `~/.local/share/...`).
/// drift calls this in the UI isolate right before it spawns the database
/// isolate (which then opens the path it was given), so the move never runs
/// inside the database connection. The result is memoized for the process:
/// two simultaneous opens run the move once.
///
/// - the new file exists: it is used, the old one is left alone (a newer
///   file is never overwritten);
/// - no old file exists: the support folder is used;
/// - only the old file exists: a consistent snapshot of it (its `-wal`
///   included, whatever has not been checkpointed) is written with SQLite's
///   `VACUUM INTO` to a temporary name in the new folder, flushed, opened and
///   checked, and renamed into place (atomic, same folder); then the folder is
///   flushed and the old files are deleted, sidecars first. Files are never
///   moved one by one: a crash at any step leaves the old database complete
///   in Documents, or the new one complete, never a main file in one folder
///   and its WAL in the other. The check and the move run under an exclusive
///   lock file in the new folder, so a second app instance waits and then
///   finds the move done;
/// - any failure (the support folder cannot be made, Documents is unreadable
///   such as a broken link, the snapshot fails) is logged with the file and the
///   OS error, and the old folder is used exactly as before this change, so
///   no new empty database is ever created that would win on a later start.
///
/// An older app version, after this move, starts a new database in Documents.
///
/// An instance that holds the old database open without a SQLite lock (idle,
/// rollback-journal mode, any app version) is found by its open files in
/// `/proc/<pid>/fd`: while another process has the old file, or its sidecars,
/// open, nothing is moved at this start. Checked before the snapshot and again
/// under the SQLite lock right before the rename, the last point where the
/// move can still be skipped.
///
/// [documents], [support], [log], [step], [syncDirectory] and [openElsewhere]
/// replace the platform pieces in tests; [step] is told the name of each
/// completed step; [openElsewhere] gets the paths to look for and answers
/// the process ids (with the path) of other processes that have one open.
Future<Directory> linuxDeviceDatabaseDirectory({
  Future<Directory> Function()? documents,
  Future<Directory> Function()? support,
  void Function(String message)? log,
  void Function(String step)? step,
  void Function(String path)? syncDirectory,
  Map<int, String> Function(List<String> paths)? openElsewhere,
}) => _resolved ??= _resolve(
  documents ?? getApplicationDocumentsDirectory,
  support ?? getApplicationSupportDirectory,
  log ?? debugPrint,
  step ?? (_) {},
  syncDirectory ?? _syncDirectory,
  openElsewhere ?? _openInOtherProcesses,
);

Future<Directory> _resolve(
  Future<Directory> Function() documents,
  Future<Directory> Function() support,
  void Function(String) log,
  void Function(String) step,
  void Function(String) syncDirectory,
  Map<int, String> Function(List<String>) openElsewhere,
) async {
  final Directory source;
  try {
    source = await documents();
  } catch (e) {
    // As before this change: drift's default asks the same question and fails
    // the same way. Guessing "no old database" could hide one.
    log('Documents folder unavailable (${_describe(e)}).');
    rethrow;
  }
  final Directory target;
  try {
    target = await support();
    await target.create(recursive: true);
  } catch (e) {
    log(
      'Application support folder unavailable (${_describe(e)}); '
      'keeping the database in the documents folder.',
    );
    return source;
  }
  if (source.path == target.path) return target;

  final file = '$deviceDatabaseName.sqlite';
  final newFile = File('${target.path}/$file');
  var at = source.path;
  try {
    at = '${source.path}/$file';
    if (!await _oldDatabaseExists(source, file)) return target;
    // Taken even when the new file exists: it may be a move of another
    // instance that is not finished (the lock is held until the old files are
    // gone), and that file must not be used before.
    at = '${target.path}/$file.lock';
    final lock = await File(at).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      step('locked');
      // Another instance may have moved it while this one waited.
      if (await newFile.exists()) return target;
      await _move(
        File('${source.path}/$file'),
        newFile,
        log,
        step,
        syncDirectory,
        openElsewhere,
        (path) => at = path,
      );
    } finally {
      await lock.close();
    }
  } catch (e) {
    log(
      'Moving the device database failed at $at (${_describe(e)}); '
      'keeping it in ${source.path}.',
    );
    // A database that was already there (a finished move, a lock that cannot
    // be taken) wins; otherwise the old one is used where it is.
    try {
      if (await newFile.exists()) return target;
    } catch (_) {}
    return source;
  }
  return target;
}

/// Whether the old database exists. Throws when that cannot be told: a
/// Documents folder, or one of its parents, that is a broken link, not a
/// folder, or unreadable would otherwise look like "no old database" and a new
/// empty one would hide it.
Future<bool> _oldDatabaseExists(Directory source, String file) async {
  if (await _absent(source.path)) return false;
  if (await FileSystemEntity.type(source.path) !=
      FileSystemEntityType.directory) {
    throw FileSystemException('Documents is not a folder', source.path);
  }
  // Reading the folder fails when it is unreadable (an unmounted target).
  await source.list().drain<void>();
  return File('${source.path}/$file').exists();
}

/// Whether [path] truly does not exist: it is missing and no entry of that name
/// (a link whose target is gone) is in its parent.
Future<bool> _absent(String path) async {
  if (await FileSystemEntity.type(path) != FileSystemEntityType.notFound) {
    return false;
  }
  final parent = Directory(path).parent;
  if (parent.path == path) return true;
  if (await _absent(parent.path)) return true;
  if (await FileSystemEntity.type(parent.path) !=
      FileSystemEntityType.directory) {
    throw FileSystemException('Not a folder', parent.path);
  }
  final name = path.substring(path.lastIndexOf('/') + 1);
  await for (final entry in parent.list(followLinks: false)) {
    if (entry.path.substring(entry.path.lastIndexOf('/') + 1) == name) {
      throw FileSystemException('A broken link', path);
    }
  }
  return true;
}

/// Writes the snapshot, publishes it and deletes the old files, all while the
/// old database is held by an exclusive SQLite lock of this connection.
Future<void> _move(
  File old,
  File newFile,
  void Function(String) log,
  void Function(String) step,
  void Function(String) syncDirectory,
  Map<int, String> Function(List<String>) openElsewhere,
  void Function(String) at,
) async {
  void requireNotOpenElsewhere() {
    final open = openElsewhere([
      for (final suffix in ['', '-journal', '-wal', '-shm'])
        '${old.path}$suffix',
    ]);
    if (open.isNotEmpty) {
      final MapEntry(:key, :value) = open.entries.first;
      throw FileSystemException(
        'Database open in process $key, not moved',
        value,
      );
    }
  }

  final staged = File('${newFile.path}.migrating');
  var published = false;
  Database? from;
  try {
    // Leftovers of a crashed move (only ever made under the lock).
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File('${staged.path}$suffix');
      if (await f.exists()) await f.delete();
    }
    at(old.path);
    requireNotOpenElsewhere();
    // Kept open until the end: it sees commits of other connections
    // (`data_version`) and, once exclusive, keeps them out.
    from = sqlite3.open(old.path, mode: OpenMode.readWrite);
    final version = _userVersion(from);
    final seen = _dataVersion(from);
    at(staged.path);
    from.execute('VACUUM INTO ?', [staged.path]);
    step('snapshot');
    final handle = await staged.open(mode: FileMode.append);
    try {
      await handle.flush();
    } finally {
      await handle.close();
    }
    syncDirectory(newFile.parent.path);
    step('flushed');
    final copy = sqlite3.open(staged.path, mode: OpenMode.readOnly);
    try {
      final check = copy.select('PRAGMA integrity_check').first.values.first;
      if (check != 'ok' || _userVersion(copy) != version) {
        throw FileSystemException('Snapshot failed verification', staged.path);
      }
    } finally {
      copy.close();
    }
    step('verified');

    // Nobody else may write the old database from here on, or a commit made
    // after the snapshot would be lost with the old files. In WAL mode the
    // exclusive lock cannot be had while any other connection (an instance
    // that has not taken our file lock, such as an older version, or one that
    // fell back to Documents) has the database open: then nothing is moved.
    at(old.path);
    try {
      from.execute('PRAGMA locking_mode=EXCLUSIVE');
      from.execute('BEGIN IMMEDIATE');
    } on SqliteException catch (e) {
      throw FileSystemException(
        'Database in use by another connection, not moved (${e.message})',
        old.path,
      );
    }
    if (_dataVersion(from) != seen) {
      throw FileSystemException(
        'Database changed during the move, not moved',
        old.path,
      );
    }

    requireNotOpenElsewhere();
    at(newFile.path);
    await staged.rename(newFile.path);
    published = true;
    step('renamed');
    try {
      syncDirectory(newFile.parent.path);
    } catch (e) {
      // Until the old files are gone nothing was written to the new one, so
      // publication can still be taken back. When it cannot, it stands: the
      // new database wins on the next start, so this session uses it too.
      if (await _unpublish(newFile)) rethrow;
      log(
        'Flushing the folder failed at ${newFile.path} (${_describe(e)}); '
        'the new database is in place and is used.',
      );
    }
    step('synced');
  } catch (_) {
    // Only what this move made is removed; the old files are untouched.
    try {
      from?.close();
    } catch (_) {}
    if (!published || await _unpublish(newFile)) {
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        try {
          final f = File('${staged.path}$suffix');
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    rethrow;
  }
  // The new database is complete and in place; the old files are leftovers.
  // Sidecars go first so a stale WAL can never meet a later main file.
  try {
    for (final suffix in ['-wal', '-shm', '-journal', '']) {
      final leftover = File('${old.path}$suffix');
      try {
        if (await leftover.exists()) await leftover.delete();
      } catch (e) {
        log(
          'Old database file ${leftover.path} not deleted (${_describe(e)}).',
        );
      }
    }
  } finally {
    try {
      from.close();
    } catch (_) {}
  }
  step('old-deleted');
}

/// Takes the publication back. True when the new file is no longer there.
Future<bool> _unpublish(File newFile) async {
  try {
    if (await newFile.exists()) await newFile.delete();
  } catch (_) {}
  try {
    return !await newFile.exists();
  } catch (_) {
    return false;
  }
}

/// The other processes of this user that have one of [paths] open, found in
/// `/proc/<pid>/fd` (pid and the path). Unreadable entries are skipped; without
/// `/proc` nothing is found.
Map<int, String> _openInOtherProcesses(List<String> paths) {
  final found = <int, String>{};
  try {
    final wanted = {...paths};
    for (final path in paths) {
      try {
        wanted.add(File(path).resolveSymbolicLinksSync());
      } catch (_) {}
    }
    for (final process in Directory('/proc').listSync(followLinks: false)) {
      final pid = int.tryParse(process.path.split('/').last);
      if (pid == null || pid == io.pid) continue;
      try {
        for (final fd in Directory('${process.path}/fd').listSync()) {
          try {
            final target = Link(fd.path).targetSync();
            if (wanted.contains(target)) {
              found[pid] = target;
              break;
            }
          } catch (_) {}
        }
      } catch (_) {}
    }
  } catch (_) {}
  return found;
}

int _dataVersion(Database db) =>
    db.select('PRAGMA data_version').first.values.first as int;

int _userVersion(Database db) =>
    db.select('PRAGMA user_version').first.values.first as int;

String _describe(Object e) {
  if (e is FileSystemException) {
    final os = e.osError;
    final path = e.path == null || e.path!.isEmpty ? '' : '${e.path}: ';
    return os == null
        ? '$path${e.message}'
        : '$path${os.message} (errno ${os.errorCode}), ${e.message}';
  }
  return '${e.runtimeType}: $e';
}

/// The errno of the native call that just failed, as the OS reports it.
OSError _lastOsError() {
  final lib = DynamicLibrary.process();
  final location = lib
      .lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
        Platform.isMacOS ? '__error' : '__errno_location',
      );
  final code = location().value;
  final message = lib
      .lookupFunction<
        Pointer<Utf8> Function(Int32),
        Pointer<Utf8> Function(int)
      >('strerror')(code)
      .toDartString();
  return OSError(message, code);
}

/// fsync of a folder, so a rename in it survives a power loss.
void _syncDirectory(String path) {
  final lib = DynamicLibrary.process();
  final open = lib
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('open');
  final fsync = lib.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'fsync',
  );
  final close = lib.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  final c = path.toNativeUtf8();
  try {
    final fd = open(c, 0); // O_RDONLY
    if (fd < 0) {
      throw FileSystemException(
        'Cannot open folder to flush',
        path,
        _lastOsError(),
      );
    }
    try {
      if (fsync(fd) != 0) {
        throw FileSystemException('Cannot flush folder', path, _lastOsError());
      }
    } finally {
      close(fd);
    }
  } finally {
    calloc.free(c);
  }
}
