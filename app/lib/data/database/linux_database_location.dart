import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import 'device_database.dart' show deviceDatabaseName;

/// The folder of the device database on Linux (S13).
///
/// Linux has never been released, so nothing is moved or deleted. Drift's
/// default put the file in the documents folder
/// (`~/Documents/blackholecast.sqlite`), which a person sees; new installs use
/// the app data folder (`getApplicationSupportDirectory`).
///
/// - Any directory entry at `Documents/blackholecast.sqlite` (a dangling link
///   included, it is not followed) means the database exists: Documents keeps
///   being used.
/// - Only a clean "not there" picks the support folder.
/// - Any doubt (the check fails, the support folder cannot be resolved) uses
///   Documents, exactly as before this change.
/// - A Documents lookup that throws is not guessed around: the error
///   propagates, as drift's own default would.
///
/// [documents], [support], [typeOf] and [log] replace the platform pieces in
/// tests.
Future<Directory> linuxDeviceDatabaseDirectory({
  Future<Directory> Function()? documents,
  Future<Directory> Function()? support,
  FileSystemEntityType Function(String path)? typeOf,
  void Function(String message)? log,
}) async {
  final docs = await (documents ?? getApplicationDocumentsDirectory)();
  final say = log ?? debugPrint;
  try {
    final type = (typeOf ?? _typeWithoutLinks)(
      '${docs.path}/$deviceDatabaseName.sqlite',
    );
    if (type != FileSystemEntityType.notFound) return docs;
    return await (support ?? getApplicationSupportDirectory)();
  } catch (e) {
    say(
      'Cannot pick the database folder ($e); '
      'using the documents folder.',
    );
    return docs;
  }
}

FileSystemEntityType _typeWithoutLinks(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false);
