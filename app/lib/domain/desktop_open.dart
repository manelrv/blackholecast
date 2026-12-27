/// What Windows and Linux hand the app from outside: command-line arguments
/// (a double-clicked `.opml` file, a `blackholecast://` link) and files
/// dropped on the window. Pure Dart.
library;

import 'opml_files.dart';

/// Reads the file at a path the OS gave the app (a command-line argument or a
/// drop) the way the native "open with" bridges of the other platforms do:
/// the name and the bytes, or the failure.
typedef OpenedFileReader = Future<OpenedOpmlFile> Function(String path);

/// Something the command line asks the app to open.
sealed class DesktopOpenItem {
  const DesktopOpenItem();
}

/// An `.opml` file (OPML import) or a data export `.zip` (data import), by
/// its path.
final class DesktopOpenFile extends DesktopOpenItem {
  const DesktopOpenFile(this.path);

  final String path;
}

/// What [classifyDesktopOpen] makes of one command-line argument: a file to
/// import, or null for anything else (flags, other files), which is ignored.
DesktopOpenItem? classifyDesktopOpen(String arg) =>
    _isArchivePath(arg) ? DesktopOpenFile(arg) : null;

bool _isArchivePath(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.opml') || lower.endsWith('.zip');
}
