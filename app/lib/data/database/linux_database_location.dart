import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import 'device_database.dart' show deviceDatabaseName;

/// Renames [from] to the path [to]; replaced in tests to simulate a failure
/// (a rename across file systems throws).
typedef DatabaseFileRename = Future<File> Function(File from, String to);

/// The folder of the device database on Linux, moving an existing database
/// there first.
///
/// Until now the Linux file lived in the documents folder (drift's default,
/// `~/Documents/blackholecast.sqlite`), which a person sees; it belongs in the
/// app data folder (`getApplicationSupportDirectory`, `~/.local/share/...`).
/// Called by drift right before it opens the file (so in the database isolate,
/// never blocking the UI, and for every opening), and idempotent:
///
/// - the new file exists, or no old one does: nothing moves, the support
///   folder is used (a newer file is never overwritten, the old one is left
///   alone);
/// - only the old file exists: it moves with its `-wal`, `-shm` and
///   `-journal` (the sidecars first, the main file last, so a half-done move
///   never looks finished). Each is renamed; if a rename fails the ones done
///   are put back and the files are copied instead (to a `.migrating` name,
///   flushed, size verified, renamed into place), and the old files are
///   deleted only after every copy is in place;
/// - any failure leaves the old files where they were, is logged, and the
///   old folder is used, so the user keeps their data and the move is tried
///   again at the next start.
///
/// [documents], [support], [rename] and [log] replace the platform pieces in
/// tests.
Future<Directory> linuxDeviceDatabaseDirectory({
  Future<Directory> Function()? documents,
  Future<Directory> Function()? support,
  DatabaseFileRename? rename,
  void Function(String message)? log,
}) async {
  final target = await (support ?? getApplicationSupportDirectory)();
  final Directory source;
  try {
    source = await (documents ?? getApplicationDocumentsDirectory)();
  } catch (_) {
    // No documents folder: there is no old database to move.
    return target;
  }
  if (source.path == target.path) return target;
  final file = '$deviceDatabaseName.sqlite';
  try {
    if (await File('${target.path}/$file').exists() ||
        !await File('${source.path}/$file').exists()) {
      return target;
    }
  } catch (_) {
    return target;
  }
  try {
    await target.create(recursive: true);
    await _moveDatabase(
      source,
      target,
      file,
      rename ?? (from, to) => from.rename(to),
      log ?? debugPrint,
    );
    return target;
  } catch (e) {
    (log ?? debugPrint)(
      'Moving the device database failed (${e.runtimeType}); '
      'keeping it in the documents folder.',
    );
    return source;
  }
}

Future<void> _moveDatabase(
  Directory source,
  Directory target,
  String file,
  DatabaseFileRename rename,
  void Function(String) log,
) async {
  // Sidecars first, the main file last: its presence is what says "moved".
  final names = <String>[];
  for (final name in ['$file-wal', '$file-shm', '$file-journal', file]) {
    if (await File('${source.path}/$name').exists()) names.add(name);
  }
  String from(String n) => '${source.path}/$n';
  String to(String n) => '${target.path}/$n';

  final renamed = <String>[];
  try {
    for (final n in names) {
      await rename(File(from(n)), to(n));
      renamed.add(n);
    }
    return;
  } catch (_) {
    // Put back what moved, then copy. A rollback that fails is a failure.
    for (final n in renamed.reversed) {
      await File(to(n)).rename(from(n));
    }
  }

  final staged = <String>[];
  final placed = <String>[];
  try {
    for (final n in names) {
      final copy = await File(from(n)).copy('${to(n)}.migrating');
      staged.add(copy.path);
      final handle = await copy.open(mode: FileMode.append);
      try {
        await handle.flush();
      } finally {
        await handle.close();
      }
      if (await copy.length() != await File(from(n)).length()) {
        throw FileSystemException('Copy size differs', from(n));
      }
    }
    for (final n in names) {
      await rename(File('${to(n)}.migrating'), to(n));
      placed.add(n);
    }
  } catch (_) {
    // Only what this move created is removed; the old files are untouched.
    for (final path in staged) {
      await _deleteQuietly(File(path));
    }
    for (final n in placed) {
      await _deleteQuietly(File(to(n)));
    }
    rethrow;
  }
  for (final n in names) {
    try {
      await File(from(n)).delete();
    } catch (e) {
      log('Old database file $n not deleted (${e.runtimeType}).');
    }
  }
}

Future<void> _deleteQuietly(File f) async {
  try {
    if (await f.exists()) await f.delete();
  } catch (_) {}
}
