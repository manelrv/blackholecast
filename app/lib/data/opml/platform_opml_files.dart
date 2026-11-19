import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../domain/opml_files.dart';
import 'opml_parser.dart';

/// [OpmlFilePicker] over the system document picker (`file_picker`). Any file
/// type is allowed: apps export OPML as `.opml`, `.xml` or `.txt`.
class SystemOpmlFilePicker implements OpmlFilePicker {
  const SystemOpmlFilePicker();

  @override
  Future<List<int>?> pickFile() async {
    final file = await FilePicker.pickFile();
    if (file == null) return null;
    final length = file.lengthSync() ?? await file.length();
    if (length != null && length > opmlMaxBytes) {
      throw const OpmlParseException(OpmlParseErrorKind.tooLarge);
    }
    return file.readAsBytes();
  }
}

/// [FileSharer] over the system share sheet (`share_plus`).
class SharePlusFileSharer implements FileSharer {
  const SharePlusFileSharer();

  @override
  Future<void> shareFile({
    required String fileName,
    required List<int> bytes,
    required String mimeType,
    ShareOrigin? origin,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: mimeType)],
        fileNameOverrides: [fileName],
        sharePositionOrigin: origin == null
            ? null
            : Rect.fromLTWH(
                origin.left,
                origin.top,
                origin.width,
                origin.height,
              ),
      ),
    );
  }
}
