import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/opml_files.dart' show incomingAudioDirName;

/// Where native puts the scratch copies of incoming audio, and the rule for
/// trusting a path it sends: the importer reads it and then deletes it, so the
/// path must be a regular file inside the app's private cache folder
/// [incomingAudioDirName], checked on the real file system, not on the text of
/// the path (a `..` segment or a link out of the folder is not trusted). The
/// checks are synchronous (a few metadata calls on the app's own cache).
class IncomingAudioGuard {
  /// [root] gives the folder (null when it is unknown: nothing is trusted).
  IncomingAudioGuard(this._root);

  /// The guard of the app: `<cache>/incoming_audio` from `path_provider`
  /// (Android `cacheDir`, iOS Caches: where native stages).
  IncomingAudioGuard.system() : _root = _systemRoot;

  final Future<String?> Function() _root;

  static Future<String?> _systemRoot() async {
    try {
      final cache = await getTemporaryDirectory();
      return '${cache.path}${Platform.pathSeparator}$incomingAudioDirName';
    } on Object {
      return null;
    }
  }

  /// The canonical path of [path] when it is a regular file (not a link, not a
  /// folder) directly inside the private folder; null otherwise.
  Future<String?> verify(String path) async {
    try {
      final root = await _root();
      if (root == null) return null;
      final canonicalRoot = Directory(root).resolveSymbolicLinksSync();
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type != FileSystemEntityType.file) return null;
      final canonical = File(path).resolveSymbolicLinksSync();
      final separator = Platform.pathSeparator;
      if (!canonical.startsWith('$canonicalRoot$separator')) return null;
      if (canonical.substring(canonicalRoot.length + 1).contains(separator)) {
        return null;
      }
      return canonical;
    } on FileSystemException {
      return null;
    }
  }

  /// Deletes [path] only when [verify] accepts it.
  Future<void> delete(String path) async {
    final verified = await verify(path);
    if (verified == null) return;
    try {
      File(verified).deleteSync();
    } on FileSystemException {
      // Already gone, or the system clears the cache itself.
    }
  }
}
