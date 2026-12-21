import 'dart:io' show Directory;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;

import '../../domain/local_file_picker.dart';

/// What the system picker is asked for on [platform]: the file type, the
/// extensions to filter by and the folder to open in.
///
/// The folder is [folder] on macOS, Windows and Linux when [folderExists] says
/// it is still there; otherwise null and the system chooses. `file_picker`
/// ignores it on Android and iOS, so it is not passed there.
///
/// Android shows every file. Its picker filters by MIME type, `file_picker`
/// only offers it through extensions mapped by the system's `MimeTypeMap`
/// (an extension it does not know is dropped from the filter), and the same
/// format is exposed under different MIME types (an `.mp4` or `.webm` audio
/// file as `video/mp4`, `video/webm`), so any filter there can hide a file the
/// import accepts. The import refuses what it does not accept and says why.
({FileType type, List<String>? extensions, String? initialDirectory})
localFilePickerRequest(
  TargetPlatform platform,
  List<String> extensions, {
  String? folder,
  bool Function(String folder) folderExists = _directoryExists,
}) {
  final desktop =
      platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux;
  final initialDirectory = desktop && folder != null && folderExists(folder)
      ? folder
      : null;
  return platform == TargetPlatform.android
      ? (type: FileType.any, extensions: null, initialDirectory: null)
      : (
          type: FileType.custom,
          extensions: extensions,
          initialDirectory: initialDirectory,
        );
}

bool _directoryExists(String path) => Directory(path).existsSync();

/// [LocalFilePicker] over the system document picker (`file_picker`): several
/// files at once, filtered to the accepted extensions where the platform can
/// (see [localFilePickerRequest]).
class SystemLocalFilePicker implements LocalFilePicker {
  const SystemLocalFilePicker(this._platform);

  final TargetPlatform _platform;

  @override
  Future<List<PickedAudio>> pick(
    List<String> extensions, {
    String? initialDirectory,
  }) async {
    final request = localFilePickerRequest(
      _platform,
      extensions,
      folder: initialDirectory,
    );
    final files = await FilePicker.pickFiles(
      initialDirectory: request.initialDirectory,
      type: request.type,
      allowedExtensions: request.extensions,
    );
    return [for (final f in files) PickedAudio(path: f.path, name: f.name)];
  }
}
