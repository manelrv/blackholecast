import 'dart:io';

import '../../domain/download_manager.dart';
import '../../domain/local_files.dart';

/// The [LocalEpisodeFiles] the player uses: an episode under the reserved feed
/// URL of My files (see [localFilesFeedUrl]) plays from its copy in the app's
/// storage, everything else is answered by [_downloads]. Nothing is pinned for
/// a local file: only the automatic deletion of downloads waits on pins, and
/// the copy of a local file is only ever deleted by the user.
class LocalFilesEpisodeFiles implements LocalEpisodeFiles {
  LocalFilesEpisodeFiles(this._library, this._downloads);

  final LocalFileLibrary _library;
  final LocalEpisodeFiles _downloads;

  @override
  Future<String?> localPath(Uri feedUrl, String guid) async {
    if (!isLocalFeedUrl(feedUrl)) return _downloads.localPath(feedUrl, guid);
    final file = await _library.get(guid);
    if (file == null || !await File(file.path).exists()) return null;
    return file.path;
  }

  @override
  void pin(Uri feedUrl, String guid) {
    if (!isLocalFeedUrl(feedUrl)) _downloads.pin(feedUrl, guid);
  }

  @override
  void unpin(Uri feedUrl, String guid) {
    if (!isLocalFeedUrl(feedUrl)) _downloads.unpin(feedUrl, guid);
  }
}
