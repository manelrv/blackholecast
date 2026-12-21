import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/transcription_model.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/format_bytes.dart';
import '../widgets/group_label.dart';

String modelName(AppLocalizations l10n, TranscriptionModelId id) =>
    switch (id) {
      TranscriptionModelId.standard => l10n.modelNameStandard,
      TranscriptionModelId.best => l10n.modelNameBest,
    };

/// The measured speed of a model on this device, in words: slower than the
/// audio ("~1.5× the audio length") or faster ("about 10× faster than the
/// audio"). [factor] is processing time / audio time.
String modelSpeedText(AppLocalizations l10n, double factor, String locale) {
  String number(double value) => NumberFormat(
    '#,##0.#',
    locale,
  ).format(value >= 10 ? value.roundToDouble() : value);
  return factor >= 1
      ? l10n.modelSpeedSlower(number(factor))
      : l10n.modelSpeedFaster(number(1 / factor));
}

String modelFailureText(
  AppLocalizations l10n,
  ModelFailure failure,
  int? needed,
  String locale,
) => switch (failure) {
  ModelFailure.noNetwork => l10n.modelFailureNoNetwork,
  ModelFailure.wifiRequired => l10n.modelFailureWifiRequired,
  ModelFailure.network => l10n.modelFailureNetwork,
  ModelFailure.server => l10n.modelFailureServer,
  ModelFailure.corrupt => l10n.modelFailureCorrupt,
  ModelFailure.storage => l10n.modelFailureStorage,
  ModelFailure.insufficientSpace => l10n.modelFailureInsufficientSpace(
    formatBytes(needed ?? 0, locale),
  ),
};

/// Settings > Storage: the on-device transcription models (D34, S2, S5): each
/// with its size and state (download, progress, resume, delete after a
/// confirmation) and the default model selector. Nothing here runs a
/// transcription.
class TranscriptionModelsSection extends ConsumerWidget {
  const TranscriptionModelsSection({super.key});

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TranscriptionModel model,
  ) async {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final name = modelName(l10n, model.id);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.modelDeleteTitle(name)),
        content: Text(l10n.modelDeleteBody(formatBytes(model.bytes, locale))),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            key: const ValueKey('model-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.modelActionDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(transcriptionModelManagerProvider).delete(model.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final manager = ref.watch(transcriptionModelManagerProvider);
    final statuses = ref.watch(transcriptionModelStatusesProvider).value ?? {};
    final defaultId =
        ref.watch(defaultTranscriptionModelProvider).value ??
        TranscriptionModelId.standard;
    final speeds =
        ref.watch(transcriptionSpeedsProvider).value ??
        const <TranscriptionModelId, double>{};
    final colors = BhcColors.of(context);
    final theme = Theme.of(context);

    Widget row(TranscriptionModel model) {
      final id = model.id;
      final status = statuses[id] ?? const ModelStatus.absent();
      final name = modelName(l10n, id);
      final percent = (status.progress * 100).floor();
      final state = switch (status.phase) {
        ModelPhase.absent => l10n.modelStateAbsent,
        ModelPhase.downloading => l10n.modelStateDownloading(percent),
        ModelPhase.verifying => l10n.modelStateVerifying,
        ModelPhase.paused => l10n.modelStatePaused(percent),
        ModelPhase.ready => l10n.modelStateReady,
      };
      final factor = status.phase == ModelPhase.ready ? speeds[id] : null;
      final line = [
        formatBytes(model.bytes, locale),
        state,
        if (id == defaultId) l10n.modelDefaultMark,
        if (factor != null) modelSpeedText(l10n, factor, locale),
      ].join(' · ');
      final failure = status.failure;
      final working = status.phase == ModelPhase.downloading;
      final (
        String label,
        String semantics,
        VoidCallback? onPressed,
        IconData icon,
      ) = switch (status.phase) {
        ModelPhase.absent => (
          l10n.modelActionDownload,
          l10n.modelDownloadLabel(name),
          () => manager.download(id),
          Icons.download_outlined,
        ),
        ModelPhase.paused => (
          l10n.modelActionResume,
          l10n.modelResumeLabel(name),
          () => manager.download(id),
          Icons.download_outlined,
        ),
        ModelPhase.downloading => (
          l10n.modelActionCancel,
          l10n.modelCancelLabel(name),
          () => manager.cancel(id),
          Icons.close,
        ),
        ModelPhase.ready => (
          l10n.modelActionDelete,
          l10n.modelDeleteLabel(name),
          () => _confirmDelete(context, ref, model),
          Icons.delete_outline,
        ),
        ModelPhase.verifying => ('', '', null, Icons.hourglass_empty),
      };
      return Padding(
        key: ValueKey('model-row-${id.name}'),
        padding: const EdgeInsets.symmetric(
          horizontal: BhcSpacing.edge,
          vertical: 6,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: theme.textTheme.titleMedium),
                  Text(
                    line,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                  if (working || status.phase == ModelPhase.paused)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Semantics(
                        label: state,
                        child: LinearProgressIndicator(
                          value: status.progress,
                          minHeight: 3,
                        ),
                      ),
                    ),
                  if (status.phase == ModelPhase.verifying)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: LinearProgressIndicator(minHeight: 3),
                    ),
                  if (failure != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        modelFailureText(
                          l10n,
                          failure,
                          status.neededBytes,
                          locale,
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            if (onPressed != null)
              Semantics(
                label: semantics,
                button: true,
                excludeSemantics: true,
                child: TextButton.icon(
                  key: ValueKey('model-action-${id.name}'),
                  // No padding after the label: its end is the trailing edge
                  // the switches end on. The tap target stays 48 dp high.
                  style: TextButton.styleFrom(
                    padding: const EdgeInsetsDirectional.only(start: 12),
                  ),
                  onPressed: onPressed,
                  icon: Icon(icon, size: 18),
                  label: Text(label),
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GroupLabel(l10n.settingsTranscriptionModels),
        for (final model in transcriptionModels) row(model),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.md,
            BhcSpacing.edge,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.modelDefaultTitle,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<TranscriptionModelId>(
                showSelectedIcon: false,
                segments: [
                  for (final model in transcriptionModels)
                    ButtonSegment(
                      value: model.id,
                      label: Text(modelName(l10n, model.id)),
                    ),
                ],
                selected: {defaultId},
                onSelectionChanged: (selection) => ref
                    .read(transcriptionModelPreferencesProvider)
                    .setDefault(selection.first),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l10n.modelDefaultHint,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.modelsNote, style: theme.textTheme.bodySmall),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
