/// Import of the data export ZIP (D22 phase 5, T2 of
/// `odd/tasks/data-export.md`): what the Settings action asks for.
///
/// Pure Dart: the reader and the merge live in `data/export/` and
/// `data/sync/`.
library;

/// Why an archive was refused. Nothing was written in any of these cases.
enum DataImportFailure {
  /// Not a ZIP, or damaged (a bad checksum inside the ZIP, unreadable data).
  unreadable,

  /// A ZIP that is not a BlackholeCast export (no README, none of its files).
  notAnExport,

  /// A file declares a `formatVersion` newer than this app reads.
  unsupportedVersion,

  /// A file is not what the format says: it does not parse, or an item lacks
  /// a key or has a value of the wrong type.
  malformed,

  /// More entries or bytes than an export can hold (a zip bomb guard).
  tooLarge,

  /// An entry name that could leave the archive (a path outside it, a link).
  unsafePath,

  /// A transcript file does not match the `sha256` the index gives it.
  checksumMismatch,

  /// The database or the disk failed while merging; the database was rolled
  /// back to what it was.
  failed,
}

/// The archive was refused: [failure] says why and [file] names the entry the
/// problem is in, when there is one (a name from the format, never user data).
class DataImportException implements Exception {
  const DataImportException(this.failure, [this.file]);

  final DataImportFailure failure;
  final String? file;

  @override
  String toString() => 'DataImportException(${failure.name}, $file)';
}

/// The kinds of data an import reports, in the order the summary lists them.
enum DataImportType {
  subscriptions,
  episodes,
  history,
  stats,
  bookmarks,
  queue,
  smartLists,
  folders,
  radio,
  settings,
  transcripts,
}

/// What an import did to one [DataImportType]: items that were new here
/// ([added]), replaced an older stored one ([updated], a newer removal
/// included) and left alone ([skipped]: the device has the same or a newer
/// one, or sync's own limits refuse the item).
class DataImportCounts {
  const DataImportCounts({
    this.added = 0,
    this.updated = 0,
    this.skipped = 0,
    this.notImportable = 0,
  });

  final int added;
  final int updated;
  final int skipped;

  /// Items the archive carries but that cannot be imported: their identifier
  /// was removed by the export (S5 of `odd/tasks/data-export.md`, it embedded
  /// a password). Never written and never counted in [total].
  final int notImportable;

  /// Items that went through the merge.
  int get total => added + updated + skipped;
}

/// The result of a finished import.
class DataImportSummary {
  const DataImportSummary({
    required this.counts,
    this.transcriptFilesFailed = 0,
    this.statsFromOtherDevices = false,
  });

  /// Counts by type; a type the archive had nothing of is absent.
  final Map<DataImportType, DataImportCounts> counts;

  /// Transcripts that were merged but whose text could not be saved.
  final int transcriptFilesFailed;

  /// Counters of another device were merged: they stay on this device unless
  /// that device syncs them (only a device's own counters are ever sent).
  final bool statsFromOtherDevices;

  int get added => counts.values.fold(0, (sum, c) => sum + c.added);
  int get updated => counts.values.fold(0, (sum, c) => sum + c.updated);
  int get skipped => counts.values.fold(0, (sum, c) => sum + c.skipped);
  int get notImportable =>
      counts.values.fold(0, (sum, c) => sum + c.notImportable);
}

/// How far an import is.
enum DataImportStage { reading, merging }

abstract interface class DataImporter {
  /// Merges the export [archive] into this device's data (never replaces,
  /// never deletes what the archive does not carry a newer removal for).
  /// Throws [DataImportException]; on any failure nothing is left behind.
  Future<DataImportSummary> import(
    List<int> archive, {
    void Function(DataImportStage)? onStage,
  });
}

/// The largest archive an import reads (compressed bytes, as the file is).
const dataImportMaxArchiveBytes = 256 * 1024 * 1024;

/// Device file access for the import, behind an interface so the UI and its
/// tests never touch platform channels.
abstract interface class DataArchivePicker {
  /// Lets the user choose a ZIP and returns its bytes, or null when the user
  /// cancels. Throws [DataImportException] (`tooLarge`) for a file over
  /// [dataImportMaxArchiveBytes] without reading it, and any other error when
  /// the file cannot be read.
  Future<List<int>?> pickArchive();
}
