import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/auto_transcription.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// What the queue of this Mac is doing, as one line; null when it is not
/// wanted ([enabled] false: the general switch is off and no podcast is on
/// Always, S14; nothing to say). Paused says why (signed out, quota full, no
/// model, low battery).
String? autoTranscriptionStatusText(
  AppLocalizations l10n, {
  required bool enabled,
  required AutoTranscriptionState state,
  required List<AutoTranscriptionItem> pending,
}) {
  if (!enabled) return null;
  return switch (state) {
    AutoTranscriptionPaused(:final reason) => switch (reason) {
      AutoTranscriptionPauseReason.notSignedIn =>
        l10n.autoTranscribePausedSignedOut,
      AutoTranscriptionPauseReason.quotaFull => l10n.autoTranscribePausedQuota,
      AutoTranscriptionPauseReason.modelNotReady =>
        l10n.autoTranscribePausedModel,
      AutoTranscriptionPauseReason.lowBattery =>
        l10n.autoTranscribeWaitingBattery,
    },
    AutoTranscriptionWorking(:final episode) =>
      l10n.autoTranscribeStatusWorking(
        pending.isEmpty ? 1 : pending.length,
        episode.episode.title,
      ),
    AutoTranscriptionIdle() =>
      pending.isEmpty
          ? l10n.autoTranscribeStatusIdle
          : l10n.autoTranscribeStatusQueued(pending.length),
  };
}

/// The queue status line of the Mac (design 02 frame a): a small icon and the
/// text of [autoTranscriptionStatusText]; nothing while neither the general
/// switch nor any podcast's Always asks for the queue.
/// Only built where the queue exists (`PlatformServices.autoTranscription`).
class AutoTranscriptionStatusLine extends ConsumerWidget {
  const AutoTranscriptionStatusLine({super.key, this.padding});

  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A podcast on Always is transcribed with the general switch off too.
    final enabled =
        (ref.watch(autoTranscriptionSettingProvider).value?.enabled ?? false) ||
        ref.watch(anyPodcastAlwaysProvider);
    final state =
        ref.watch(autoTranscriptionStateProvider).value ??
        const AutoTranscriptionIdle();
    final pending =
        ref.watch(autoTranscriptionPendingProvider).value ?? const [];
    final text = autoTranscriptionStatusText(
      AppLocalizations.of(context),
      enabled: enabled,
      state: state,
      pending: pending,
    );
    if (text == null) return const SizedBox.shrink();
    final paused = state is AutoTranscriptionPaused;
    final muted = BhcColors.of(context).muted;
    return Padding(
      padding:
          padding ??
          const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.sm,
          ),
      child: Row(
        children: [
          Icon(
            paused ? Icons.pause_circle_outline : Icons.sync,
            size: 16,
            color: muted,
          ),
          const SizedBox(width: BhcSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: paused ? BhcColors.of(context).text : muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
