/// Choosing audio files to add to My files (I42, S2). Pure Dart.
library;

import 'local_files.dart' show LocalFileImportFailure;

/// A file the user chose: where it can be read, and the name they know it by
/// (the path may be a temporary copy).
class PickedAudio {
  const PickedAudio({required this.path, required this.name, this.refusal});

  /// Null when the platform gave no local path.
  final String? path;
  final String name;

  /// Why the platform already knows the file cannot be added (it refused to
  /// copy it): the import does not try and shows this reason.
  final LocalFileImportFailure? refusal;
}

/// The system file picker.
abstract interface class LocalFilePicker {
  /// Asks for one or more files, limited to [extensions] (without the dot)
  /// where the platform can; empty when the user cancels. The picker opens in
  /// [initialDirectory] where the platform can (desktop) and the folder still
  /// exists.
  Future<List<PickedAudio>> pick(
    List<String> extensions, {
    String? initialDirectory,
  });
}
