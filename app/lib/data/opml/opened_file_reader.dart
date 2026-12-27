import 'dart:io';

import '../../domain/data_import.dart';
import '../../domain/opml_files.dart';
import 'opml_parser.dart';

/// Reads a file the OS gave the app by path (Windows and Linux: a
/// command-line argument or a drop) like the native bridges of the other
/// platforms: its base name and bytes, or `tooLarge` (over the OPML limit,
/// or the archive limit for a `.zip`, checked before reading) or
/// `unreadable`. Never throws.
Future<OpenedOpmlFile> readOpenedFile(String path) async {
  final name = path.substring(path.lastIndexOf(RegExp(r'[/\\]')) + 1);
  final limit = name.toLowerCase().endsWith('.zip')
      ? dataImportMaxArchiveBytes
      : opmlMaxBytes;
  try {
    final file = File(path);
    if (await file.length() > limit) {
      return OpenedOpmlFile(
        fileName: name,
        failure: OpenedOpmlFailure.tooLarge,
      );
    }
    return OpenedOpmlFile(fileName: name, bytes: await file.readAsBytes());
  } on Object {
    return OpenedOpmlFile(
      fileName: name,
      failure: OpenedOpmlFailure.unreadable,
    );
  }
}
