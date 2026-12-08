import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../transcripts/generated_transcripts_screen.dart';
import '../widgets/transcript_mark.dart';

/// The Transcript card of the episode detail (design 02, frame d): "Transcribed
/// by your Mac" with the way to manage it in Transcripts, or "Queued on your
/// Mac" with "It will appear here by itself when it is ready" and no button
/// (there is nothing to press). Nothing for an episode with neither mark.
class EpisodeTranscriptCard extends ConsumerWidget {
  const EpisodeTranscriptCard({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final mark = ref.watch(
      episodeTranscriptMarkProvider(episodeMarkKey(podcast, episode)),
    );
    final icon = transcriptMarkIcon(mark);
    if (icon == null) return const SizedBox.shrink();
    final done =
        mark == EpisodeTranscriptMark.transcribedByMac ||
        mark == EpisodeTranscriptMark.transcribedByComputer;
    return Container(
      key: const ValueKey('episode-transcript-mark'),
      margin: const EdgeInsets.only(top: BhcSpacing.md),
      padding: const EdgeInsets.all(BhcSpacing.md),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: colors.text),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      transcriptMarkText(l10n, mark)!,
                      style: theme.textTheme.titleSmall,
                    ),
                    if (!done)
                      Text(
                        l10n.transcriptMarkPendingHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (done)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => openGeneratedTranscripts(context),
                child: Text(l10n.transcriptsManage),
              ),
            ),
        ],
      ),
    );
  }
}
