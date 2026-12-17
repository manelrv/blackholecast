/// Imports a data export ZIP (T2 of `odd/tasks/data-export.md`).
///
/// 1. The archive is read and validated on a short-lived isolate
///    ([readDataArchive]); transcript files are staged in a scratch directory
///    that is always removed. Nothing of the app's data is touched, so any
///    refusal leaves everything as it was.
/// 2. The items are merged by [SyncEngine.mergeImported]: one database
///    transaction (the sync merge rule, plus the outbox entries of the
///    winners), so a failure rolls everything back.
/// 3. Only after that commit are the winning transcripts' texts saved through
///    the transcript store (indexed for search), like a pulled transcript; the
///    database never refers to a file that was not written for a failed
///    merge. A text that cannot be saved is counted in the summary.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../domain/data_import.dart';
import '../../domain/sync.dart';
import '../api/generated/exports.dart';
import '../database/sync_keys.dart';
import '../sync/sync_engine.dart';
import 'archive_import_reader.dart';

class ArchiveDataImporter implements DataImporter {
  ArchiveDataImporter({
    required this.engine,
    required this.tempDirectory,
    this.limits = const DataImportLimits(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Merges the items ([SyncEngine.merging]).
  final SyncEngine engine;

  /// Where transcript files are staged; the staging directory inside it is
  /// deleted before [import] returns.
  final Future<Directory> Function() tempDirectory;

  /// The bounds on an archive (the defaults outside tests).
  final DataImportLimits limits;

  @override
  Future<DataImportSummary> import(
    List<int> archive, {
    void Function(DataImportStage)? onStage,
  }) async {
    final bytes = archive is Uint8List ? archive : Uint8List.fromList(archive);
    onStage?.call(DataImportStage.reading);
    final Directory staging;
    try {
      staging = await (await tempDirectory()).createTemp('bhc-import-');
    } catch (_) {
      throw const DataImportException(DataImportFailure.failed);
    }
    try {
      final ReadArchive read;
      // Locals only: the isolate must not capture this object (the database).
      final path = staging.path;
      final bounds = limits;
      try {
        read = await Isolate.run(() => readDataArchive(bytes, path, bounds));
      } on DataImportException {
        rethrow;
      } catch (_) {
        throw const DataImportException(DataImportFailure.unreadable);
      }
      // A stamp in the future is clamped to the import moment, in the clock
      // every repository stamps with (the device clock corrected by the
      // learned server offset), sampled once here, after validation (the server's
      // bound is its clock plus 2 minutes; the narrower window means any real
      // edit made after the import, even seconds later, beats the file on a
      // re-import). An archive
      // that needed clamping keeps the bound of its first import (recorded
      // under its SHA-256, in the merge transaction), so the same file
      // imported later clamps to the same stamps: they are equal to the
      // stored ones, nothing changes and nothing is queued, and the file
      // still cannot beat what the user edited after that first import.
      final ledgerKey = '${SyncKeys.importClampPrefix}${read.archiveSha256}';
      final recorded = await engine.recordedClampBound(ledgerKey);
      final bound = recorded ?? await engine.stampClockMs(_clock());
      final clamped = clampStamps(read.changes, bound);
      final SyncChanges changes;
      try {
        changes = SyncChanges.fromJson(read.changes);
      } catch (_) {
        throw const DataImportException(DataImportFailure.malformed);
      }
      onStage?.call(DataImportStage.merging);
      final staged = {for (final t in read.transcripts) t.id: t.path};
      final ImportMergeResult merged;
      try {
        merged = await engine.mergeImported(
          changes,
          clampLedger: clamped && recorded == null ? (ledgerKey, bound) : null,
          transcriptBytes: (id) async {
            final path = staged[id];
            return path == null ? null : File(path).readAsBytes();
          },
        );
      } catch (_) {
        throw const DataImportException(DataImportFailure.failed);
      }
      return DataImportSummary(
        counts: _byType(merged.counts, read.notImportable),
        transcriptFilesFailed: merged.transcriptFilesFailed,
        statsFromOtherDevices: merged.foreignStats,
      );
    } finally {
      try {
        if (staging.existsSync()) staging.deleteSync(recursive: true);
      } on FileSystemException {
        // A leftover in the temporary directory is swept by the system.
      }
    }
  }
}

const _typeOfKind = {
  SyncKind.subscription: DataImportType.subscriptions,
  SyncKind.episodeState: DataImportType.episodes,
  SyncKind.episodeArchive: DataImportType.episodes,
  SyncKind.history: DataImportType.history,
  SyncKind.listeningStats: DataImportType.stats,
  SyncKind.bookmark: DataImportType.bookmarks,
  SyncKind.queue: DataImportType.queue,
  SyncKind.smartList: DataImportType.smartLists,
  SyncKind.folder: DataImportType.folders,
  SyncKind.podcastFolder: DataImportType.folders,
  SyncKind.radioFavourite: DataImportType.radio,
  SyncKind.setting: DataImportType.settings,
  SyncKind.podcastSettings: DataImportType.settings,
  SyncKind.episodeSort: DataImportType.settings,
  SyncKind.generatedTranscript: DataImportType.transcripts,
};

Map<DataImportType, DataImportCounts> _byType(
  Map<String, MergeCounts> counts,
  Map<String, int> notImportable,
) {
  final sums = <DataImportType, List<int>>{};
  void add(String kind, int added, int updated, int skipped, int refused) {
    final type = _typeOfKind[kind];
    if (type == null || added + updated + skipped + refused == 0) return;
    final sum = sums.putIfAbsent(type, () => [0, 0, 0, 0]);
    sum[0] += added;
    sum[1] += updated;
    sum[2] += skipped;
    sum[3] += refused;
  }

  for (final MapEntry(key: kind, value: c) in counts.entries) {
    add(kind, c.added, c.updated, c.skipped, 0);
  }
  for (final MapEntry(key: kind, value: n) in notImportable.entries) {
    add(kind, 0, 0, 0, n);
  }
  return {
    for (final type in DataImportType.values)
      if (sums[type] case final s?)
        type: DataImportCounts(
          added: s[0],
          updated: s[1],
          skipped: s[2],
          notImportable: s[3],
        ),
  };
}
