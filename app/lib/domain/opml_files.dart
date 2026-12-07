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
}

/// Why the system could not hand over a file the user opened with the app.
enum OpenedOpmlFailure { tooLarge, unreadable }

/// A file the user opened with BlackholeCast from outside the app (Files,
/// Finder, a file manager, a mail attachment): its [fileName] and either its
/// [bytes] or the [failure] that stopped the native side from reading it.
class OpenedOpmlFile {
  const OpenedOpmlFile({required this.fileName, this.bytes, this.failure});

  final String fileName;
  final List<int>? bytes;
  final OpenedOpmlFailure? failure;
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
