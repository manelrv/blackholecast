/// "My files" (I42, D54): audio the user added, copied into the app and played
/// in the normal player. Pure Dart. Local only (S4): nothing here is synced.
library;

import 'podcast.dart';

/// The feed URL every local file plays under. It is not a feed: its scheme is
/// neither http nor https, so nothing can fetch it, and no row of `podcasts` or
/// `episodes` exists for it. The player, the listening state and the history
/// know a local file by this URL and its [LocalFile.id] as GUID. The text is
/// its own normalization (`normalizeFeedUrl` returns it unchanged), so it is
/// what the tables hold.
const localFilesFeedUrlText = 'blackholecast-local://my-files';

/// [localFilesFeedUrlText] as a [Uri].
final localFilesFeedUrl = Uri.parse(localFilesFeedUrlText);

/// Whether [feedUrl] (a [Uri], or the normalized text stored in the tables) is
/// the reserved feed URL of My files. The one rule every filter uses: sync,
/// export and refresh never handle what it matches.
bool isLocalFeedUrl(Object? feedUrl) {
  final text = feedUrl is Uri ? feedUrl.toString() : feedUrl;
  return text is String && text.toLowerCase() == localFilesFeedUrlText;
}

/// The audio formats My files accepts, by lower-case file extension, with the
/// MIME type each plays as. The one definition of the accepted formats: the
/// import checks it (name and content) and the UI lists it.
const localFileMimeByExtension = {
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

/// The accepted extensions, without the dot (for a file picker's filter and
/// for the list of formats shown to the user).
final localFileExtensions = List<String>.unmodifiable(
  localFileMimeByExtension.keys,
);

/// A file of My files, as the data layer reads it.
class LocalFile {
  const LocalFile({
    required this.id,
    required this.title,
    required this.path,
    required this.originalName,
    required this.sizeBytes,
    required this.mimeType,
    required this.addedAt,
    this.artist,
    this.album,
    this.duration,
    this.coverPath,
    this.renamedTitle,
  });

  /// Random id (32 hex digits); the GUID of the file under
  /// [localFilesFeedUrl].
  final String id;

  /// What the tags said, else the file name without its extension.
  final String title;

  /// The user's own title, when they renamed the file.
  final String? renamedTitle;
  final String? artist;
  final String? album;

  /// From the tags; null when they do not say.
  final Duration? duration;

  /// Absolute path of the copy in the app's storage.
  final String path;

  /// Absolute path of the embedded cover saved beside the copy.
  final String? coverPath;

  /// The name of the file as the user had it.
  final String originalName;
  final int sizeBytes;
  final String mimeType;

  /// When it was imported (UTC).
  final DateTime addedAt;

  /// The title to show: the user's, else the tags'.
  String get displayTitle => renamedTitle ?? title;

  /// The podcast the player plays this file under: only in memory, never
  /// stored. Its title is the album (else the artist), so the player's
  /// subtitle shows what the tags say and no UI text is needed here.
  Podcast get podcast => Podcast(
    feedUrl: localFilesFeedUrl,
    title: album ?? artist ?? '',
    author: artist,
    imageUrl: coverPath == null ? null : Uri.file(coverPath!),
    addedAt: addedAt,
  );

  /// The episode the player plays this file as: only in memory, never stored.
  Episode get episode => Episode(
    guid: id,
    title: displayTitle,
    enclosure: Enclosure(
      url: localFilesFeedUrl.replace(path: '/$id'),
      lengthBytes: sizeBytes,
      mimeType: mimeType,
    ),
    imageUrl: coverPath == null ? null : Uri.file(coverPath!),
    publishedAt: addedAt,
    duration: duration,
    firstSeenAt: addedAt,
  );
}

/// Why an import was refused.
enum LocalFileImportFailure {
  /// Not an audio file this app can play (by name and content).
  unsupported,

  /// The source cannot be read (missing, no permission) or the copy could not
  /// be written (full disk).
  unreadable,
}

/// An import that was refused; nothing was copied or stored.
class LocalFileImportException implements Exception {
  const LocalFileImportException(this.failure, [this.detail]);

  final LocalFileImportFailure failure;
  final String? detail;

  @override
  String toString() =>
      'LocalFileImportException(${failure.name}${detail == null ? '' : ': $detail'})';
}

/// The user's own audio files.
abstract interface class LocalFileLibrary {
  /// Every file, newest first; emits on listen and after every change.
  Stream<List<LocalFile>> watchAll();

  /// Bytes the copies use; emits on listen and after every change.
  Stream<int> watchTotalBytes();

  /// The file with [id], null when it is not stored.
  Future<LocalFile?> get(String id);

  /// Copies the file at [sourcePath] into the app's storage, reads its tags and
  /// cover and stores it. [originalName] is the name the user knows it by when
  /// [sourcePath] is a temporary one (a picker or a share). Throws
  /// [LocalFileImportException] and leaves no copy and no row when the file is
  /// not supported or cannot be read.
  Future<LocalFile> import(String sourcePath, {String? originalName});

  /// Gives the file the display title [title] (trimmed); null or blank removes
  /// the user's title so the tags' (or the file name) show again. Only the
  /// stored title changes: never the copy, never the original. Does nothing
  /// for an id that is not stored.
  Future<void> rename(String id, String? title);

  /// Removes the file: its row, its listening state, history, queue entry and
  /// bookmarks, its copy and its cover. The row goes first, in one transaction with the state, so a
  /// failure while unlinking never leaves a row pointing at a missing file (a
  /// copy left behind is removed by [removeStrays]).
  Future<void> delete(String id);

  /// Deletes the files of the storage folder that no row claims (an import or a
  /// delete that was interrupted). Never touches a claimed file.
  Future<void> removeStrays();
}
