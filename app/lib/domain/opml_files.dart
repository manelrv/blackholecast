/// Device file access OPML import and export need, behind interfaces so the
/// UI and its tests never touch platform channels.
///
/// Pure Dart: no Flutter, I/O or storage concerns.
library;

abstract interface class OpmlFilePicker {
  /// Lets the user choose any file and returns its bytes, or null when the
  /// user cancels. Throws `OpmlParseException` (tooLarge) for files over the
  /// OPML limit without reading them, and any other error when the file
  /// cannot be read.
  Future<List<int>?> pickFile();
}

/// Where the share sheet should point on large screens (iPad popover).
class ShareOrigin {
  const ShareOrigin(this.left, this.top, this.width, this.height);

  final double left;
  final double top;
  final double width;
  final double height;
}

abstract interface class FileSharer {
  /// Opens the system share sheet with a file named [fileName].
  Future<void> shareFile({
    required String fileName,
    required List<int> bytes,
    required String mimeType,
    ShareOrigin? origin,
  });

  /// Opens the system share sheet with [text] (share links, D55).
  Future<void> shareText(String text, {ShareOrigin? origin});
}

/// Why the system could not hand over a file the user opened with the app.
enum OpenedOpmlFailure { tooLarge, unreadable }

/// A file the user opened with BlackholeCast from outside the app (Files,
/// Finder, a file manager, a mail attachment, the share sheet): its
/// [fileName] and either its [bytes] or the [failure] that stopped the native
/// side from reading it.
///
/// An [audio] file (the native side classified it by type or extension, T5) is
/// too big to read into memory: native copied it to a scratch file and sends
/// its [path] instead of [bytes]. The path is always inside
/// [incomingAudioDirName]; the file is the receiver's to delete.
class OpenedOpmlFile {
  const OpenedOpmlFile({
    required this.fileName,
    this.bytes,
    this.failure,
    this.audio = false,
    this.path,
  });

  final String fileName;
  final List<int>? bytes;
  final OpenedOpmlFailure? failure;
  final bool audio;
  final String? path;
}

/// The folder, inside the app's cache, where native puts the scratch copies of
/// incoming audio (opened or shared files, watched-folder documents) until the
/// import has read them. The only place a path from native may point to: the
/// receiver deletes it after the import.
const incomingAudioDirName = 'incoming_audio';

/// Whether [path] is a scratch file native made: absolute, a direct child of a
/// folder named [incomingAudioDirName], no `..` segment.
bool isIncomingAudioPath(String path) {
  if (!path.startsWith('/') && !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) {
    return false;
  }
  final parts = path.split(RegExp(r'[\\/]'));
  if (parts.contains('..') || parts.length < 2) return false;
  return parts.last.isNotEmpty &&
      parts[parts.length - 2] == incomingAudioDirName;
}

abstract interface class IncomingOpmlSource {
  /// Calls [onFile] for every file opened with the app: the ones that arrived
  /// before this call (a cold start), once each, and every later one.
  void listen(void Function(OpenedOpmlFile file) onFile);
}

/// No native side (tests, Windows, Linux).
class NoIncomingOpmlSource implements IncomingOpmlSource {
  const NoIncomingOpmlSource();

  @override
  void listen(void Function(OpenedOpmlFile file) onFile) {}
}
