import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/data_export.dart';
import '../../domain/opml_files.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// "Export all your data" (D22 phase 5): builds the ZIP with a progress
/// dialog, then hands it to the platform's share or save flow, like the OPML
/// export. [context] is the tapped widget, used to anchor the share popover on
/// large screens.
Future<void> exportAllData(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);

  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? () {
          final topLeft = box.localToGlobal(Offset.zero);
          return ShareOrigin(
            topLeft.dx,
            topLeft.dy,
            box.size.width,
            box.size.height,
          );
        }()
      : null;

  final progress = ValueNotifier<DataExportProgress>(
    const DataExportProgress(0, 0),
  );
  // The dialog is not awaited: it stays until the export ends.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        key: const ValueKey('data-export-progress'),
        title: Text(l10n.exportAllPreparing),
        content: ValueListenableBuilder<DataExportProgress>(
          valueListenable: progress,
          builder: (_, p, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(
                value: p.total == 0 ? null : p.done / p.total,
              ),
              if (p.total > 0) ...[
                const SizedBox(height: 12),
                Text(l10n.exportAllTranscripts(p.done, p.total)),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  DataExport? export;
  try {
    export = await ref
        .read(dataExporterProvider)
        .export(onProgress: (p) => progress.value = p);
  } catch (_) {
    export = null;
  } finally {
    if (navigator.mounted) navigator.pop();
    progress.dispose();
  }
  if (export == null) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.exportAllFailed)));
    return;
  }
  try {
    await ref
        .read(fileSharerProvider)
        .shareFile(
          fileName: export.fileName,
          bytes: export.bytes,
          mimeType: 'application/zip',
          origin: origin,
        );
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.exportAllFailed)));
  }
}
