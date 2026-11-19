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
