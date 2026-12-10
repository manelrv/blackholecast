import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/opml_import_controller.dart';
import '../widgets/feed_error_message.dart';
import '../widgets/bhc_app_bar.dart';

/// The three steps of an OPML import (S4) on one route: preview and choose,
/// progress, summary. Owns [controller] and disposes it on leaving; podcasts
/// already imported stay.
class OpmlImportScreen extends StatefulWidget {
  const OpmlImportScreen({super.key, required this.controller});

  final OpmlImportController controller;

  @override
  State<OpmlImportScreen> createState() => _OpmlImportScreenState();
}

class _OpmlImportScreenState extends State<OpmlImportScreen> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = widget.controller;
    return Scaffold(
      appBar: BhcAppBar(title: Text(l10n.opmlImportTitle)),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => switch (controller.phase) {
          OpmlImportPhase.preview => _Preview(controller: controller),
          OpmlImportPhase.importing => _Progress(controller: controller),
          OpmlImportPhase.done => _Summary(controller: controller),
        },
      ),
    );
  }
}

/// Asks where to start (S3), once per import, then runs it; imports directly
/// when it would add no new podcast. Dismissing the
/// question (Cancel, outside tap, back) cancels: nothing is imported and the
/// preview stays as it was.
Future<void> _chooseAndStart(
  BuildContext context,
  OpmlImportController controller,
) async {
  if (controller.selectedNewCount == 0) {
    await controller.start();
    return;
  }
  final choice = await showDialog<OpmlStartPoint>(
    context: context,
    builder: (_) => const _StartPointDialog(),
  );
  if (choice == null) return;
  await controller.start(startPoint: choice);
}

class _StartPointDialog extends StatelessWidget {
  const _StartPointDialog();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.opmlStartTitle),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(l10n.opmlStartOnlyNew),
            subtitle: Text(l10n.opmlStartOnlyNewHint),
            onTap: () => Navigator.of(context).pop(OpmlStartPoint.onlyNew),
          ),
          ListTile(
            title: Text(l10n.opmlStartAllUnplayed),
            onTap: () => Navigator.of(context).pop(OpmlStartPoint.allUnplayed),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.controller});

  final OpmlImportController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final entries = controller.entries;
    final count = controller.selectedCount;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text(l10n.opmlFoundCount(entries.length))),
              TextButton(
                onPressed: controller.selectAll,
                child: Text(l10n.opmlSelectAll),
              ),
              TextButton(
                onPressed: controller.selectNone,
                child: Text(l10n.opmlSelectNone),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return CheckboxListTile(
                value: entry.selected,
                onChanged: entry.alreadySubscribed
                    ? null
                    : (value) => controller.setSelected(index, value ?? false),
                title: Text(entry.feed.title),
                subtitle: Text(
                  entry.alreadySubscribed
                      ? '${entry.feed.feedUrl.host} · '
                            '${l10n.opmlAlreadySubscribed}'
                      : entry.feed.feedUrl.host,
                ),
                controlAffinity: ListTileControlAffinity.leading,
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: count == 0
                    ? null
                    : () => unawaited(_chooseAndStart(context, controller)),
                child: Text(l10n.opmlImportButton(count)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.controller});

  final OpmlImportController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final total = controller.total;
    final finished = controller.finished;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.opmlImporting,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: total == 0 ? null : finished / total,
            ),
            const SizedBox(height: 8),
            Text(l10n.opmlProgress(finished, total)),
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: controller.cancelled ? null : controller.cancel,
              child: Text(l10n.opmlCancelImport),
            ),
          ],
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.controller});

  final OpmlImportController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final failed = controller.failed;
    final canRetry = controller.retryable.isNotEmpty;
    final subscribed = controller.alreadySubscribed.length;
    final notImported = controller.cancelled
        ? controller.notImported.length
        : 0;
    return Column(
      children: [
        Expanded(
          child: ListView(
            children: [
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: Text(l10n.opmlSummaryAdded(controller.added.length)),
              ),
              if (subscribed > 0)
                ListTile(
                  leading: const Icon(Icons.library_add_check_outlined),
                  title: Text(l10n.opmlSummaryAlreadySubscribed(subscribed)),
                ),
              if (notImported > 0)
                ListTile(
                  leading: const Icon(Icons.cancel_outlined),
                  title: Text(l10n.opmlSummaryCancelled(notImported)),
                ),
              if (failed.isNotEmpty) ...[
                ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: Text(l10n.opmlSummaryFailed(failed.length)),
                ),
                for (final entry in failed)
                  ListTile(
                    contentPadding: const EdgeInsetsDirectional.only(
                      start: 72,
                      end: 16,
                    ),
                    title: Text(entry.feed.title),
                    subtitle: Text(feedErrorMessage(l10n, entry.errorKind!)),
                  ),
              ],
            ],
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                if (canRetry) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: controller.retryFailed,
                      child: Text(l10n.opmlRetryFailed),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.opmlDone),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
