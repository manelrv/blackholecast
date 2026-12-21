import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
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
  Future<void> shareText(String text, {ShareOrigin? origin}) =>
      _shareText(text, origin);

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

Future<void> _shareText(String text, ShareOrigin? origin) async {
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      sharePositionOrigin: origin == null
          ? null
          : Rect.fromLTWH(origin.left, origin.top, origin.width, origin.height),
    ),
  );
}

/// Opens the system save dialog; returns where the file went, or null when
/// the user cancelled.
typedef SaveFile = Future<Uri?> Function({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
});

Future<Uri?> _filePickerSaveFile({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
}) => FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType);

/// [FileSharer] for macOS, Windows and Linux: the system "Save as" dialog
/// (`file_picker`), because the desktop share sheet cannot save to disk.
///
/// On these platforms `file_picker` writes [bytes] to the chosen path itself
/// and returns it (null on cancel), so nothing is written here. Cancelling
/// completes normally; any error is thrown for the export flow to report.
class SaveDialogFileSharer implements FileSharer {
  const SaveDialogFileSharer({this.saveFile = _filePickerSaveFile});

  final SaveFile saveFile;

  /// Text goes to the platform's own share (macOS and Windows share sheets);
  /// only files need the save dialog.
  @override
  Future<void> shareText(String text, {ShareOrigin? origin}) =>
      _shareText(text, origin);

  @override
  Future<void> shareFile({
    required String fileName,
    required List<int> bytes,
    required String mimeType,
    ShareOrigin? origin,
  }) async {
    await saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(bytes),
      mimeType: mimeType,
    );
  }
}

/// The share sheet on iOS and Android, the save dialog on desktop.
FileSharer fileSharerFor(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => const SaveDialogFileSharer(),
  TargetPlatform.iOS ||
  TargetPlatform.android ||
  TargetPlatform.fuchsia => const SharePlusFileSharer(),
};
