/// "My files" (I42, D54): audio the user added, copied into the app and played
/// in the normal player. Pure Dart. Local only (S4): nothing here is synced.
library;

import 'ivoox_id.dart';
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

/// The title a file without tags gets: its name without the extension (the
/// whole name when it has none or nothing else would be left).
String localFileStem(String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  return stem.trim().isEmpty ? name : stem.trim();
}

/// The shape of the cover file names the import writes into the folder of the
/// copies: `<id>.cover.<ext>` (see `_coverExtension`). Nothing with a path
/// separator, a colon or a dot-dot can match.
final _generatedCover = RegExp(
  r'^[A-Za-z0-9_-]+\.cover\.(png|jpg|webp|gif|img)$',
);

/// Whether [name] is a cover file name the import generated. The one test
/// that decides a stored `cover_file_name` is a file of the folder of the
/// copies (read it, unlink it); anything else is never joined to a path.
bool isGeneratedCoverName(String? name) =>
    name != null && _generatedCover.hasMatch(name);

/// The remote cover a `local_files.cover_file_name` holds (S15): an absolute
/// http(s) URL with a host; null for anything else, so a stored value is
/// either such a URL or a plain generated file name. The one predicate the
/// writer, the reader and the cleanup share.
Uri? remoteCoverUri(String? text) {
  final uri = text == null ? null : Uri.tryParse(text);
  return uri != null &&
          uri.isAbsolute &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty
      ? uri
      : null;
}

/// The audio formats My files accepts, by lower-case file extension: the MIME
/// type each plays as and whether it is one of the [common] formats the screens
/// name (the rest is "and more"). The one table of the accepted formats: the
/// import checks it (name and content) and the UI lists it. The common ones
/// come first, in the order they are shown.
const localFileFormats = <String, ({String mime, bool common})>{
  'mp3': (mime: 'audio/mpeg', common: true),
  'm4a': (mime: 'audio/mp4', common: true),
  'opus': (mime: 'audio/opus', common: true),
  'ogg': (mime: 'audio/ogg', common: true),
  'flac': (mime: 'audio/flac', common: true),
  'wav': (mime: 'audio/wav', common: true),
  'm4b': (mime: 'audio/mp4', common: false),
  'mp4': (mime: 'audio/mp4', common: false),
  'oga': (mime: 'audio/ogg', common: false),
  'aif': (mime: 'audio/aiff', common: false),
  'aiff': (mime: 'audio/aiff', common: false),
  'webm': (mime: 'audio/webm', common: false),
};

/// The MIME type each accepted extension plays as (from [localFileFormats]).
final localFileMimeByExtension = Map<String, String>.unmodifiable({
  for (final e in localFileFormats.entries) e.key: e.value.mime,
});

/// The accepted extensions, without the dot (for a file picker's filter and
/// for the full list of formats shown when a file is refused).
final localFileExtensions = List<String>.unmodifiable(localFileFormats.keys);

/// The common accepted extensions, the ones named under Add audio and in the
/// empty state.
final localFileCommonExtensions = List<String>.unmodifiable([
  for (final e in localFileFormats.entries)
    if (e.value.common) e.key,
]);

/// What an iVoox episode gives a file of My files (S15, S16).
class IvooxMatch {
  const IvooxMatch({required this.title, required this.podcast, this.cover});

  /// The episode's title.
  final String title;

  /// The podcast's title: the file's artist and album (S10 groups by either,
  /// so every file of a podcast lands in one group).
  final String podcast;

  /// The episode's image, else the podcast's: a remote URL of a podcast, shown
  /// through the app's cover cache, never fetched for the file.
  final Uri? cover;
}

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
    this.coverUrl,
    this.renamedTitle,
    this.titleFinal = true,
  });

  /// Random id (32 hex digits); the GUID of the file under
  /// [localFilesFeedUrl].
  final String id;

  /// What the tags said, else the file name without its extension.
  final String title;

  /// Whether [title] is settled: false only for the file-name fallback that a
  /// followed podcast's episode (S15) or a lookup on iVoox (S16) may still
  /// replace.
  final bool titleFinal;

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

  /// The cover of the episode a followed podcast lists for this file (S15):
  /// a remote URL the app already shows for that podcast, never downloaded for
  /// the file. Only when the tags have no cover.
  final Uri? coverUrl;

  /// The iVoox audio id S16 may look up: only when the file name carries one
  /// and the title is still the file-name fallback (no tag, no local match).
  String? get ivooxLookupId => titleFinal ? null : ivooxAudioId(originalName);

  /// What shows as the cover: the embedded one, else [coverUrl].
  Uri? get imageUri => coverPath != null ? Uri.file(coverPath!) : coverUrl;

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
    imageUrl: imageUri,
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
    imageUrl: imageUri,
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

  /// Bigger than the app copies (the limits of the incoming copy).
  tooLarge,
}

/// Thrown by `LocalFileLibrary.import` when its `admit` said no: the caller
/// gave up; nothing was copied or stored and it is not a refusal to show.
class LocalFileImportNotAdmitted implements Exception {
  const LocalFileImportNotAdmitted();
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
  ///
  /// [inTransaction] runs in the same database transaction that stores the
  /// row, after it: what it writes commits with the file or not at all, and if
  /// it throws the import is rolled back (no row, no copy) and the error is
  /// rethrown. The watched folder writes its ledger entry there.
  ///
  /// [admit] is asked once the import's turn comes (after waiting for any
  /// step that holds the library, like an automatic deletion) and before
  /// anything is copied or stored: when it says false the import throws
  /// [LocalFileImportNotAdmitted] and leaves nothing. The watched folder's
  /// fence (its watch was stopped or replaced while the file waited).
  Future<LocalFile> import(
    String sourcePath, {
    String? originalName,
    Future<void> Function()? inTransaction,
    bool Function()? admit,
  });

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

  /// A player holds the file [id] (call before [LocalEpisodeFiles.localPath]
  /// reads it): while pinned it is never deleted automatically. Counted:
  /// release each [pin] with one [unpin].
  ///
  /// Returns false, and holds nothing, while a [deleteIf] of [id] is in its
  /// critical section from the final check on (the file is going; the caller
  /// goes on as for a file that is not there and must not [unpin]). A pin
  /// granted earlier makes [deleteIf] refuse.
  bool pin(String id);
  void unpin(String id);
  bool isPinned(String id);

  /// Whether an import (from any source) is running: no automatic deletion
  /// runs meanwhile.
  bool get isImporting;

  /// Deletes the file [id] only when [allowed] approves the row as it is read
  /// inside the delete's own transaction: the last check and the delete are
  /// one step, so nothing that writes between them (Keep, a setting, a new
  /// file under the same id) can be missed. [allowed] runs in that
  /// transaction (its reads see the same data; keep it to reads and the
  /// player's synchronous state). Returns whether it deleted. Refuses while an
  /// import is running or when the row is gone. If the copy cannot be removed
  /// the whole step is rolled back (row and everything else stay, the
  /// exception propagates) so a later pass tries again.
  ///
  /// The step is one critical section (a mutex shared with imports): refuses a
  /// pinned id, asks [stillAllowed] (synchronous, about what lives outside the
  /// database: the player) after the rows are deleted and the copy waits in a
  /// private trash folder, right before the commit, and gives up if a pin, an
  /// import or it say no; the copy is
  /// unlinked only after the commit and put back if the commit fails (or at the
  /// next start, from the trash folder, if the app died in between).
  Future<bool> deleteIf(
    String id,
    Future<bool> Function(LocalFile current) allowed, {
    bool Function()? stillAllowed,
  });

  /// Deletes the files of the storage folder that no row claims (an import or a
  /// delete that was interrupted). Never touches a claimed file.
  Future<void> removeStrays();

  /// S15: gives each file whose name carries an iVoox id (and that lacks a
  /// tag) the title, podcast (as artist and album) and cover of the stored
  /// episode of a followed podcast that has that id. Local data only: no
  /// network, nothing synced. Idempotent; does nothing for a feed that is not
  /// followed. Returns how many files changed.
  Future<int> completeFromFollowed();

  /// S16: gives the file [id] what [match] (read from iVoox, on the user's
  /// request) says, by the same rules as [completeFromFollowed]: the title
  /// only while it is the file-name fallback, the artist, album and cover only
  /// where missing; the title becomes final. Returns whether the file changed;
  /// false, and nothing written, for an id that is not stored.
  Future<bool> completeFromLookup(String id, IvooxMatch match);
}
