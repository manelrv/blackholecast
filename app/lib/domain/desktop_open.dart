/// What Windows and Linux hand the app from outside: command-line arguments
/// (a double-clicked `.opml` file, a `blackholecast://` link) and files
/// dropped on the window. Pure Dart.
library;

import 'file_drop.dart';
import 'opml_files.dart';
import 'share_link.dart';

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

/// A share link (D55): `blackholecast://share/<code>`, which the share page's
/// "Open" button uses, or the `https://share.blackholecast.com/<code>` URL.
final class DesktopOpenShare extends DesktopOpenItem {
  const DesktopOpenShare(this.link);

  final ShareLink link;
}

/// What [classifyDesktopOpen] makes of one command-line argument: a share
/// link, a file to import, or null for anything else (flags, other files,
/// other links), which is ignored.
///
/// A URL and a path are never mixed up. A string with a URI scheme is a URL:
/// only a share link that
/// [parseShareLink] accepts is taken, and a `file:` URL (empty or `localhost`
/// authority, no query or fragment) is converted to the path it names;
/// anything else, a rejected share link included, is dropped without its
/// extension being looked at.
///
/// One letter and a colon is a **Windows drive** (`C:\x`, or `C:x` relative to
/// that drive's folder), a path, only when [windows] is true and the string
/// has no `?` or `#` (not valid in a Windows file name); everywhere else it is
/// a URI scheme like any other, so `x:opaque?filename=feed.opml` is no file.
DesktopOpenItem? classifyDesktopOpen(String arg, {required bool windows}) {
  if (!_hasScheme(arg, windows)) {
    return _isArchivePath(arg) ? DesktopOpenFile(arg) : null;
  }
  final link = parseShareLink(arg);
  if (link != null) return DesktopOpenShare(link);
  final path = _localFilePath(arg);
  if (path != null && _isArchivePath(path)) return DesktopOpenFile(path);
  return null;
}

final _schemePattern = RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]+:');
final _singleLetterColon = RegExp(r'^[A-Za-z]:');

bool _hasScheme(String arg, bool windows) {
  if (_schemePattern.hasMatch(arg)) return true;
  if (!_singleLetterColon.hasMatch(arg)) return false;
  final drive = windows && !arg.contains('?') && !arg.contains('#');
  return !drive;
}

String? _localFilePath(String arg) {
  try {
    final uri = Uri.parse(arg);
    if (uri.scheme.toLowerCase() != 'file' ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        (uri.host.isNotEmpty && uri.host.toLowerCase() != 'localhost')) {
      return null;
    }
    // Always the POSIX form of the path part: no host, so no UNC path, and
    // a drive path (`/C:/x`) is turned into `C:/x`.
    // A malformed percent escape is not a path (Uri.parse would quietly turn it into a literal %).
    if (RegExp(r'%(?![0-9A-Fa-f]{2})').hasMatch(arg)) return null;
    var path = Uri.decodeComponent(uri.path);
    if (path.isEmpty || path.contains('\u0000')) return null;
    // Never a Windows network or device path (`//server/share`,
    // `\\server\share`, `\\?\`, in any mix of separators, however they were
    // written or escaped): a local file URL names a local file.
    if (RegExp(r'^[\\/]{2}').hasMatch(path)) return null;
    if (RegExp(r'^/[A-Za-z]:[\\/]').hasMatch(path)) path = path.substring(1);
    return path;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

bool _isArchivePath(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.opml') || lower.endsWith('.zip');
}

/// A drop split the way the macOS window does (`OpmlOpenBridge.planDrop`): at
/// most one `.opml` or `.zip` (the [archive], which has its own import flow)
/// and the [others], which go to My files. More than one `.opml`/`.zip` is
/// [refused] as a whole.
class DropPlan {
  const DropPlan({this.archive, this.others = const [], this.refused = false});

  final DroppedFile? archive;
  final List<DroppedFile> others;
  final bool refused;
}

/// The most files a Windows or Linux drop may hold; a bigger one is refused
/// whole by native code and by the automation.
const maxDesktopDropFiles = 256;

DropPlan planDesktopDrop(List<DroppedFile> files) {
  final archives = [
    for (final file in files)
      if (_isArchivePath(file.path)) file,
  ];
  if (archives.length > 1) return const DropPlan(refused: true);
  return DropPlan(
    archive: archives.isEmpty ? null : archives.single,
    others: [
      for (final file in files)
        if (!_isArchivePath(file.path)) file,
    ],
  );
}
