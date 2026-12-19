/// The Android folder whose new audio is added to My files (I42, S2, T7).
/// Pure Dart.
library;

/// The folder the user chose: [uri] is the document tree URI the app holds a
/// persisted read permission for, [name] what the user knows it by.
class WatchedFolder {
  const WatchedFolder({required this.uri, required this.name});

  final String uri;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is WatchedFolder && other.uri == uri && other.name == name;

  @override
  int get hashCode => Object.hash(uri, name);
}

/// One file of the folder (the folder itself, not its subfolders).
class WatchedEntry {
  const WatchedEntry({
    required this.id,
    required this.name,
    required this.lastModified,
  });

  /// The provider's document id: stable for the file, never a path.
  final String id;

  /// The name shown in the folder; only informative (the extension decides
  /// whether it is looked at; the import decides whether it is audio).
  final String name;

  /// Milliseconds since the epoch; 0 when the provider does not say.
  final int lastModified;
}

/// Why the folder could not be used.
enum WatchedFolderProblem {
  /// The persisted permission is gone (the user revoked it, or the system
  /// dropped it): the setting turns itself off.
  revoked,

  /// The folder no longer exists: the setting turns itself off.
  missing,

  /// The system could not give a usable folder when choosing it; nothing is
  /// stored.
  pickFailed,
}

class WatchedFolderException implements Exception {
  const WatchedFolderException(this.problem);

  final WatchedFolderProblem problem;

  @override
  String toString() => 'WatchedFolderException(${problem.name})';
}

/// The platform side of the folder (the system tree picker and the
/// `ContentResolver`).
abstract interface class WatchedFolderPlatform {
  /// Whether this build has folder access at all (Android).
  bool get available;

  /// Lets the user choose a folder and takes a persistable read permission
  /// for it; null when the user cancels. Throws [WatchedFolderException]
  /// (`pickFailed`) when the system gives nothing usable.
  Future<WatchedFolder?> pick();

  /// The files directly inside the folder (not its subfolders). Throws
  /// [WatchedFolderException] `revoked` when the permission is gone and
  /// `missing` when the folder no longer exists.
  Future<List<WatchedEntry>> list(String uri);

  /// Copies one document of the folder to a scratch file inside the
  /// incoming-audio folder and returns its path; the receiver deletes it.
  /// Throws [WatchedFolderException] `revoked` when the permission is gone, and
  /// a `LocalFileImportException` for a problem with that one document.
  Future<String> stage(String uri, String documentId);

  /// Gives back the persisted permission of the folder.
  Future<void> release(String uri);
}

/// No folder access (every platform but Android, and tests).
class NoWatchedFolderPlatform implements WatchedFolderPlatform {
  const NoWatchedFolderPlatform();

  @override
  bool get available => false;

  @override
  Future<WatchedFolder?> pick() async => null;

  @override
  Future<List<WatchedEntry>> list(String uri) async => const [];

  @override
  Future<String> stage(String uri, String documentId) =>
      throw const WatchedFolderException(WatchedFolderProblem.revoked);

  @override
  Future<void> release(String uri) async {}
}

/// What is kept on the device about the folder (never synced or exported).
abstract interface class WatchedFolderStore {
  Future<WatchedFolder?> read();

  /// Null forgets the folder.
  Future<void> write(WatchedFolder? folder);

  /// The documents of the folder at [uri] already handled, with their last
  /// modified time.
  Future<Map<String, int>> imported(String uri);

  /// Remembers [ids] as handled for the folder at [uri], keeping the rest.
  Future<void> markImported(String uri, Map<String, int> ids);

  /// Why the folder was turned off; null when it was not.
  Future<WatchedFolderProblem?> readProblem();

  Future<void> writeProblem(WatchedFolderProblem? problem);
}
