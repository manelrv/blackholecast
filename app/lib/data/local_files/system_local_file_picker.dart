import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;

import '../../domain/local_file_picker.dart';

/// [LocalFilePicker] over the system document picker (`file_picker`): several
/// files at once, filtered to the accepted extensions. Android cannot filter
/// by extension (its picker works with MIME types, and not every accepted
/// extension has one there), so it shows every audio file; the import still
/// refuses what it does not accept.
class SystemLocalFilePicker implements LocalFilePicker {
  const SystemLocalFilePicker(this._platform);

  final TargetPlatform _platform;

  @override
  Future<List<PickedAudio>> pick(List<String> extensions) async {
    final android = _platform == TargetPlatform.android;
    final files = await FilePicker.pickFiles(
      type: android ? FileType.audio : FileType.custom,
      allowedExtensions: android ? null : extensions,
    );
    return [for (final f in files) PickedAudio(path: f.path, name: f.name)];
  }
}
