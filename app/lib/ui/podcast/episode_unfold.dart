import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../episode/episode_actions.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/episode_notes_parts.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';

/// What opens under an [EpisodeRow] on wide windows (T2c of
/// `odd/tasks/adaptive-layout.md`): Play, the link to the full detail, the
/// episode actions, the notes (tappable times) and the bookmarks. It reuses
/// the detail screen's [EpisodeActions], [EpisodeNotesText] and
/// [EpisodeBookmarksSection]; Play here does not open the player.
class EpisodeUnfold extends StatelessWidget {
  const EpisodeUnfold({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  /// From this width the notes and the bookmarks sit side by side.
  static const double twoColumns = 640;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final notes = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: BhcSpacing.xs),
          child: Semantics(
            header: true,
            child: Text(l10n.episodeNotes, style: theme.textTheme.titleMedium),
          ),
        ),
        EpisodeNotesText(podcast: podcast, episode: episode),
      ],
    );
    final bookmarks = EpisodeBookmarksSection(
      podcast: podcast,
      episode: episode,
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.episodeDetailTitle,
      child: Container(
        key: ValueKey('episode-unfold-${episode.guid}'),
        width: double.infinity,
        margin: const EdgeInsetsDirectional.fromSTEB(
          BhcSpacing.edge,
          0,
          BhcSpacing.edge,
          BhcSpacing.sm,
        ),
        padding: const EdgeInsets.all(BhcSpacing.md),
        decoration: BoxDecoration(
          color: colors.raised,
          borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EpisodeActions(
              podcast: podcast,
              episode: episode,
              inline: true,
              playKey: ValueKey('episode-unfold-play-${episode.guid}'),
              afterPlay: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: BhcSpacing.touch),
                child: TextButton(
                  key: ValueKey('episode-unfold-details-${episode.guid}'),
                  onPressed: () => openEpisodeDetail(context, podcast, episode),
                  child: Text(l10n.episodeFullDetails),
                ),
              ),
            ),
            const SizedBox(height: BhcSpacing.md),
            LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < twoColumns) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [notes, bookmarks],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: notes),
                    const SizedBox(width: BhcSpacing.lg),
                    Expanded(child: bookmarks),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
