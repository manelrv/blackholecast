import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/auto_transcription.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The icon of an automatic transcription [mark]; null for none.
IconData? transcriptMarkIcon(EpisodeTranscriptMark mark) => switch (mark) {
  EpisodeTranscriptMark.none => null,
  EpisodeTranscriptMark.transcribedByMac => Icons.desktop_mac_outlined,
  EpisodeTranscriptMark.pendingOnMac => Icons.schedule,
  EpisodeTranscriptMark.transcribedByComputer => Icons.computer_outlined,
  EpisodeTranscriptMark.pendingOnComputer => Icons.schedule,
};

/// The text of an automatic transcription [mark]; null for none.
String? transcriptMarkText(
  AppLocalizations l10n,
  EpisodeTranscriptMark mark,
) => switch (mark) {
  EpisodeTranscriptMark.none => null,
  EpisodeTranscriptMark.transcribedByMac => l10n.transcriptMarkByMac,
  EpisodeTranscriptMark.pendingOnMac => l10n.transcriptMarkPending,
  EpisodeTranscriptMark.transcribedByComputer => l10n.transcriptMarkByComputer,
  EpisodeTranscriptMark.pendingOnComputer => l10n.transcriptMarkPendingComputer,
};

/// The discreet mark of an episode row (design 02, frame d): a small muted
/// icon and "Transcribed by your Mac" or "Queued on your Mac"; nothing for an
/// episode with neither. It does nothing when pressed.
class TranscriptMarkLine extends ConsumerWidget {
  const TranscriptMarkLine({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mark = ref.watch(
      episodeTranscriptMarkProvider(episodeMarkKey(podcast, episode)),
    );
    final icon = transcriptMarkIcon(mark);
    if (icon == null) return const SizedBox.shrink();
    final text = transcriptMarkText(AppLocalizations.of(context), mark)!;
    final muted = BhcColors.of(context).muted;
    return Padding(
      key: ValueKey('transcript-mark-${episode.guid}'),
      padding: const EdgeInsets.only(top: BhcSpacing.xs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: muted),
          const SizedBox(width: BhcSpacing.xs),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: muted, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
