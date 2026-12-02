import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcription_model.dart';
import '../../domain/transcription_speed.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart'
    show
        desktopSignsLoadedProvider,
        generatedTranscriptEntriesProvider,
        transcribingDesktopAvailableProvider;
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// How a duration reads in the notice: `45 min`, `2 h`, `1 h 30 min`. Over an
/// hour it is rounded to the nearest 5 minutes (an estimate, not a promise).
String formatEstimate(Duration estimate) {
  var minutes = (estimate.inSeconds / 60).round();
  if (minutes >= 60) minutes = ((minutes / 5).round()) * 5;
  if (minutes < 1) minutes = 1;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '$rest min';
  return rest == 0 ? '$hours h' : '$hours h $rest min';
}

enum _Slow { cancel, anyway, desktop }

/// The model a transcription started now would use: [model], else the
/// default when it is ready, else any ready one (the same rule as
/// `PendingTranscriptions`), else the default. The default is read as it is
/// loaded (standard until then): the notice never waits for it.
TranscriptionModelId _modelToRun(WidgetRef ref, TranscriptionModelId? model) {
  if (model != null) return model;
  final manager = ref.read(transcriptionModelManagerProvider);
  final defaultId =
      ref.read(defaultTranscriptionModelProvider).value ??
      TranscriptionModelId.standard;
  if (manager.status(defaultId).phase == ModelPhase.ready) return defaultId;
  for (final m in transcriptionModels) {
    if (manager.status(m.id).phase == ModelPhase.ready) return m.id;
  }
  return defaultId;
}

/// Before a manual transcription (android-transcription T4, S4): when this
/// device measured that the model takes longer than the audio lasts, says how
/// long this episode would take and lets the user go on, stop, or (when
/// another desktop device of the account transcribes on its own and the
/// podcast is not on Always yet) leave the podcast's new episodes to it.
///
/// Returns whether to go on: true with no notice (no measured speed, not
/// slower than the audio, unknown length) and after "Transcribe anyway";
/// false after Cancel or after choosing the desktop. It never blocks.
///
/// What the desktop choice does, and only that: the podcast's automatic
/// transcription becomes Always. The desktop transcribes the episodes
/// published after that moment, not this one (see the queue), so the notice
/// says so and nothing is transcribed here.
Future<bool> confirmTranscriptionSpeed(
  BuildContext context,
  WidgetRef ref,
  Podcast podcast,
  Episode episode, {
  TranscriptionModelId? model,
}) async {
  final length = episode.duration;
  if (length == null || length <= Duration.zero) return true;
  final double? factor;
  try {
    final id = _modelToRun(ref, model);
    factor = await ref.read(transcriptionSpeedStoreProvider).factorOf(id);
  } catch (_) {
    return true;
  }
  if (factor == null || !isSlowFactor(factor)) return true;
  if (!context.mounted) return false;

  try {
    // The reads behind "a desktop device exists" have answered.
    await ref.read(generatedTranscriptEntriesProvider.future);
    await ref.read(desktopSignsLoadedProvider.future);
  } catch (_) {
    // Then the suggestion is simply not there.
  }
  if (!context.mounted) return false;
  var suggestDesktop = ref.read(transcribingDesktopAvailableProvider);
  if (suggestDesktop) {
    try {
      final settings = await ref.read(
        podcastPlaybackSettingsProvider(normalizeFeedUrl(podcast.feedUrl))
            .future,
      );
      suggestDesktop = settings.autoTranscribe != AutoTranscribe.always;
    } catch (_) {
      suggestDesktop = false;
    }
  }
  if (!context.mounted) return false;

  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final estimate = formatEstimate(estimateTranscription(length, factor));
  final choice = await showDialog<_Slow>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        title: Text(l10n.transcribeSlowTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.transcribeSlowBody(estimate)),
              if (suggestDesktop) ...[
                const SizedBox(height: BhcSpacing.lg),
                Text(
                  l10n.transcribeSlowDesktopTitle,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: BhcSpacing.xs),
                Text(
                  l10n.transcribeSlowDesktopBody,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: BhcColors.of(context).muted,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('transcribe-slow-cancel'),
            onPressed: () => Navigator.of(context).pop(_Slow.cancel),
            child: Text(l10n.dialogCancel),
          ),
          if (suggestDesktop)
            TextButton(
              key: const ValueKey('transcribe-slow-desktop'),
              onPressed: () => Navigator.of(context).pop(_Slow.desktop),
              child: Text(l10n.transcribeSlowDesktopAction),
            ),
          TextButton(
            key: const ValueKey('transcribe-slow-anyway'),
            onPressed: () => Navigator.of(context).pop(_Slow.anyway),
            child: Text(l10n.transcribeSlowAnyway),
          ),
        ],
      );
    },
  );
  switch (choice) {
    case _Slow.anyway:
      return true;
    case _Slow.desktop:
      await ref
          .read(podcastPlaybackSettingsRepositoryProvider)
          .setAutoTranscribe(podcast.feedUrl, AutoTranscribe.always);
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.transcribeSlowDesktopDone(podcast.title))),
      );
      return false;
    case _Slow.cancel:
    case null:
      return false;
  }
}
