import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/data_import.dart';
import '../../domain/opml_files.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// "Import your data" (D22 phase 5, T2): choose a ZIP, say plainly that the
/// import merges and never deletes (but for newer removals the file holds),
/// show progress, then a summary by type. A refused file shows why, and
/// nothing was written.
Future<void> importAllData(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);

  final List<int>? archive;
  try {
    archive = await ref.read(dataArchivePickerProvider).pickArchive();
  } on DataImportException catch (e) {
    if (context.mounted) await _showError(context, e);
    return;
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.importAllReadFailed)));
    return;
  }
  if (archive == null || !context.mounted) return;
  await confirmAndImportArchive(context, ref, archive);
}

/// A ZIP dropped on the window: the same flow as [importAllData] from the
/// confirmation on, or the error the file deserves when the system could not
/// read it. Nothing is imported before the user confirms.
Future<void> importDroppedArchive(
  BuildContext context,
  WidgetRef ref,
  OpenedOpmlFile file,
) async {
  final bytes = file.bytes;
  if (bytes == null) {
    await _showError(
      context,
      DataImportException(
        file.failure == OpenedOpmlFailure.tooLarge
            ? DataImportFailure.tooLarge
            : DataImportFailure.unreadable,
      ),
    );
    return;
  }
  await confirmAndImportArchive(context, ref, bytes);
}

/// The confirmation, the progress and the summary (or the error) for an
/// [archive] already read.
Future<void> confirmAndImportArchive(
  BuildContext context,
  WidgetRef ref,
  List<int> archive,
) async {
  final l10n = AppLocalizations.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('data-import-confirm'),
      title: Text(l10n.importAllConfirmTitle),
      content: Text(l10n.importAllConfirmBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          key: const ValueKey('data-import-confirm-action'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.importAllConfirmAction),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final stage = ValueNotifier<DataImportStage>(DataImportStage.reading);
  // The dialog is not awaited: it stays until the import ends.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(
      canPop: false,
      child: ValueListenableBuilder<DataImportStage>(
        valueListenable: stage,
        builder: (_, s, _) => AlertDialog(
          key: const ValueKey('data-import-progress'),
          title: Text(
            s == DataImportStage.reading
                ? l10n.importAllReading
                : l10n.importAllMerging,
          ),
          content: const LinearProgressIndicator(),
        ),
      ),
    ),
  );

  DataImportSummary? summary;
  DataImportException? failure;
  try {
    summary = await ref
        .read(dataImporterProvider)
        .import(archive, onStage: (s) => stage.value = s);
  } on DataImportException catch (e) {
    failure = e;
  } catch (_) {
    failure = const DataImportException(DataImportFailure.failed);
  } finally {
    if (navigator.mounted) navigator.pop();
    stage.dispose();
  }
  if (!context.mounted) return;
  if (failure != null) {
    await _showError(context, failure);
    return;
  }
  await _showSummary(context, summary!);
}

String _typeLabel(AppLocalizations l10n, DataImportType type) => switch (type) {
  DataImportType.subscriptions => l10n.importTypeSubscriptions,
  DataImportType.episodes => l10n.importTypeEpisodes,
  DataImportType.history => l10n.importTypeHistory,
  DataImportType.stats => l10n.importTypeStats,
  DataImportType.bookmarks => l10n.importTypeBookmarks,
  DataImportType.queue => l10n.importTypeQueue,
  DataImportType.smartLists => l10n.importTypeSmartLists,
  DataImportType.folders => l10n.importTypeFolders,
  DataImportType.radio => l10n.importTypeRadio,
  DataImportType.settings => l10n.importTypeSettings,
  DataImportType.transcripts => l10n.importTypeTranscripts,
};

Future<void> _showSummary(BuildContext context, DataImportSummary summary) {
  final l10n = AppLocalizations.of(context);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('data-import-summary'),
      title: Text(l10n.importAllDoneTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (summary.counts.isEmpty) Text(l10n.importAllNothing),
            for (final type in DataImportType.values)
              if (summary.counts[type] case final c?) ...[
                if (c.total > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      l10n.importAllCounts(
                        _typeLabel(l10n, type),
                        c.added,
                        c.updated,
                        c.skipped,
                      ),
                    ),
                  ),
                if (c.notImportable > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      l10n.importAllNotImportable(
                        _typeLabel(l10n, type),
                        c.notImportable,
                      ),
                    ),
                  ),
              ],
            // The engine only ever sends a device's own counters.
            if (summary.statsFromOtherDevices)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(l10n.importAllStatsLocal),
              ),
            if (summary.transcriptFilesFailed > 0)
              Text(
                l10n.importAllTranscriptsFailed(summary.transcriptFilesFailed),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    ),
  );
}

Future<void> _showError(BuildContext context, DataImportException e) {
  final l10n = AppLocalizations.of(context);
  final message = switch (e.failure) {
    DataImportFailure.unreadable => l10n.importAllErrorUnreadable,
    DataImportFailure.notAnExport => l10n.importAllErrorNotExport,
    DataImportFailure.unsupportedVersion => l10n.importAllErrorVersion,
    DataImportFailure.malformed => l10n.importAllErrorMalformed,
    DataImportFailure.tooLarge => l10n.importAllErrorTooLarge,
    DataImportFailure.unsafePath => l10n.importAllErrorUnsafe,
    DataImportFailure.checksumMismatch => l10n.importAllErrorChecksum,
    DataImportFailure.failed => l10n.importAllErrorFailed,
  };
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('data-import-error'),
      title: Text(l10n.importAllErrorTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          if (e.file case final file?) ...[
            const SizedBox(height: 8),
            Text(l10n.importAllErrorFile(file)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    ),
  );
}
