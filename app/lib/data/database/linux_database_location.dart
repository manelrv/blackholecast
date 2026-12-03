import 'dart:ffi';
import 'dart:io';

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
/// [documents], [support], [log], [step] and [syncDirectory] replace the
/// platform pieces in tests; [step] is told the name of each completed step.
Future<Directory> linuxDeviceDatabaseDirectory({
  Future<Directory> Function()? documents,
  Future<Directory> Function()? support,
  void Function(String message)? log,
  void Function(String step)? step,
  void Function(String path)? syncDirectory,
}) => _resolved ??= _resolve(
  documents ?? getApplicationDocumentsDirectory,
  support ?? getApplicationSupportDirectory,
  log ?? debugPrint,
  step ?? (_) {},
  syncDirectory ?? _syncDirectory,
);

Future<Directory> _resolve(
  Future<Directory> Function() documents,
  Future<Directory> Function() support,
  void Function(String) log,
  void Function(String) step,
  void Function(String) syncDirectory,
) async {
  Directory? source;
  try {
    source = await documents();
  } catch (e) {
    // No documents folder: an old database cannot have been there.
    log('Documents folder unavailable (${_describe(e)}); no database to move.');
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
    if (source == null) rethrow;
    return source;
  }
  if (source == null || source.path == target.path) return target;

  final file = '$deviceDatabaseName.sqlite';
  final newFile = File('${target.path}/$file');
  var at = source.path;
  try {
    if (await newFile.exists()) return target;
    at = '${source.path}/$file';
    if (!await _oldDatabaseExists(source, file)) return target;
    at = '${target.path}/$file.lock';
    final lock = await File(at).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      step('locked');
      // Another instance may have moved it while this one waited.
      if (await newFile.exists()) return target;
      await _snapshot(
        File('${source.path}/$file'),
        newFile,
        step,
        syncDirectory,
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
    return source;
  }
  // The new database is complete and in place; leftovers are only noise.
  // Sidecars go first so a stale WAL can never meet a later main file.
  for (final suffix in ['-wal', '-shm', '-journal', '']) {
    final old = File('${source.path}/$file$suffix');
    try {
      if (await old.exists()) await old.delete();
    } catch (e) {
      log('Old database file ${old.path} not deleted (${_describe(e)}).');
    }
  }
  step('old-deleted');
  return target;
}

/// Whether the old database exists. Throws when that cannot be told: a
/// Documents folder that is a broken link, not a folder, or unreadable would
/// otherwise look like "no old database" and a new empty one would hide it.
Future<bool> _oldDatabaseExists(Directory source, String file) async {
  final type = await FileSystemEntity.type(source.path);
  if (type == FileSystemEntityType.notFound) {
    if (await FileSystemEntity.type(source.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException('Documents is a broken link', source.path);
    }
    return false;
  }
  if (type != FileSystemEntityType.directory) {
    throw FileSystemException('Documents is not a folder', source.path);
  }
  // Reading the folder fails when it is unreadable (an unmounted target).
  await source.list().drain<void>();
  return File('${source.path}/$file').exists();
}

Future<void> _snapshot(
  File old,
  File newFile,
  void Function(String) step,
  void Function(String) syncDirectory,
  void Function(String) at,
) async {
  final staged = File('${newFile.path}.migrating');
  try {
    // Leftovers of a crashed move (only ever made under the lock).
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File('${staged.path}$suffix');
      if (await f.exists()) await f.delete();
    }
    at(old.path);
    final int version;
    final from = sqlite3.open(old.path, mode: OpenMode.readWrite);
    try {
      version = _userVersion(from);
      at(staged.path);
      from.execute('VACUUM INTO ?', [staged.path]);
    } finally {
      from.close();
    }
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
    at(newFile.path);
    await staged.rename(newFile.path);
    step('renamed');
    syncDirectory(newFile.parent.path);
    step('synced');
  } catch (_) {
    // Only what this move made is removed; the old files are untouched.
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      try {
        final f = File('${staged.path}$suffix');
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    rethrow;
  }
}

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

/// fsync of a folder, so a rename in it survives a power loss.
void _syncDirectory(String path) {
  final open = DynamicLibrary.process()
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('open');
  final fsync = DynamicLibrary.process()
      .lookupFunction<Int32 Function(Int32), int Function(int)>('fsync');
  final close = DynamicLibrary.process()
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  final c = path.toNativeUtf8();
  try {
    final fd = open(c, 0); // O_RDONLY
    if (fd < 0) throw FileSystemException('Cannot open folder to flush', path);
    try {
      if (fsync(fd) != 0) {
        throw FileSystemException('Cannot flush folder', path);
      }
    } finally {
      close(fd);
    }
  } finally {
    calloc.free(c);
  }
}
