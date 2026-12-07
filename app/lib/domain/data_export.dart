/// Export of all your data (D22 phase 5, S1 to S4 of
/// `odd/tasks/data-export.md`): what the Settings action asks for.
///
/// Pure Dart: the ZIP writer lives in `data/export/`.
library;

import 'dart:typed_data';

/// The version of the export format, written as `formatVersion` in every JSON
/// file and in the README. A reader (import, T2) refuses a version it does not
/// know. It changes only when a file stops being readable by the older
/// reader; new optional keys do not change it.
const exportFormatVersion = 1;

/// How far an export is: [done] of [total] transcripts written to the
/// archive (both 0 while the data is read and before the transcripts start).
class DataExportProgress {
  const DataExportProgress(this.done, this.total);

  final int done;
  final int total;
}

/// Episodes of one podcast whose identifier (GUID) embedded a password and
/// was exported without it (S5 of `odd/tasks/data-export.md`): [podcast] is
/// the podcast's title, [episodes] how many episodes. Never carries a GUID.
class GuidRedaction {
  const GuidRedaction(this.podcast, this.episodes);

  final String podcast;
  final int episodes;
}

/// A finished export: the ZIP's [fileName] and [bytes], and the [redactions]
/// the archive needed (empty for nearly every library).
class DataExport {
  const DataExport({
    required this.fileName,
    required this.bytes,
    this.redactions = const [],
  });

  final String fileName;
  final Uint8List bytes;
  final List<GuidRedaction> redactions;
}

abstract interface class DataExporter {
  /// Builds the export archive of everything on this device that is yours.
  /// Throws when it cannot be built; nothing is left behind.
  Future<DataExport> export({void Function(DataExportProgress)? onProgress});
}

/// `blackholecast-export-YYYY-MM-DD.zip`, dated by [date] as given.
String dataExportFileName(DateTime date) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'blackholecast-export-${date.year.toString().padLeft(4, '0')}'
      '-${two(date.month)}-${two(date.day)}.zip';
}
