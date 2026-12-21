import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../discovery/person_widgets.dart';
import '../discovery/soundbite_section.dart';
import '../player/player_screen.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../share/share_button.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart';
import '../widgets/support_link.dart';
import '../widgets/readable_width.dart';
import 'episode_actions.dart';
import 'episode_notes_parts.dart';
import 'episode_transcript_card.dart';
import 'ivoox_preview_notice.dart';
import '../widgets/bhc_app_bar.dart';

/// Opens the detail screen of [episode] of [podcast].
Future<void> openEpisodeDetail(
  BuildContext context,
  Podcast podcast,
  Episode episode,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => EpisodeDetailScreen(podcast: podcast, episode: episode),
  ),
);

/// The detail of one episode: artwork, title, podcast (opens it), date and
/// length, progress, the primary Play / Resume / Pause button (the only amber
/// control besides the progress bar), the actions (queue, download, played,
/// archive), the Bookmarks section, the notes with tappable times and the
/// creator support link.
///
/// Play and Resume start playback (same path as a row tap: saved position,
/// per-podcast settings) and open the full player; Pause only pauses.
class EpisodeDetailScreen extends ConsumerWidget {
  const EpisodeDetailScreen({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  void _openPlayer(BuildContext context) => unawaited(
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen())),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final feed = podcast.feedUrl;
    final saved =
        ref.watch(episodeStatesProvider(feed)).value?[episode.guid] ??
        const EpisodeState();
    final length = episode.duration;
    final preview = watchIvooxPreview(ref, episode);
    final meta = [
      if (episode.publishedAt != null) l10n.episodeDate(episode.publishedAt!),
      if (preview != null)
        l10n.ivooxPreviewLength(
          episodeLength(l10n, preview),
          episodeLength(l10n, length!),
        )
      else if (length != null && length > Duration.zero)
        episodeLength(l10n, length),
    ].join(' · ');
    return Scaffold(
      appBar: BhcAppBar(
        title: Text(l10n.episodeDetailTitle),
        actions: [ShareEpisodeButton(podcast: podcast, episode: episode)],
      ),
      body: ReadableInset(
        builder: (context, inset) => SingleChildScrollView(
          padding: inset.add(
            const EdgeInsetsDirectional.fromSTEB(
              BhcSpacing.edge,
              BhcSpacing.sm,
              BhcSpacing.edge,
              BhcSpacing.xl,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: CoverImage(
                  url: episode.imageUrl ?? podcast.imageUrl,
                  size: 160,
                  radius: BhcShapes.of(context).card,
                ),
              ),
              const SizedBox(height: BhcSpacing.md),
              Semantics(
                header: true,
                child: Text(
                  displayEpisodeTitle(podcast.title, episode.title),
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              Semantics(
                button: true,
                label: l10n.episodeDetailOpenPodcast(podcast.title),
                excludeSemantics: true,
                child: InkWell(
                  key: const ValueKey('episode-detail-podcast'),
                  onTap: () => unawaited(
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => PodcastScreen(podcast: podcast),
                      ),
                    ),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: BhcSpacing.touch,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        podcast.title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.muted,
                          decoration: TextDecoration.underline,
                          decorationColor: colors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (meta.isNotEmpty)
                Text(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              IvooxPreviewNotice(podcast: podcast, episode: episode),
              _Progress(podcast: podcast, episode: episode, saved: saved),
              EpisodeActions(
                podcast: podcast,
                episode: episode,
                onStarted: () => _openPlayer(context),
              ),
              EpisodeTranscriptCard(podcast: podcast, episode: episode),
              EpisodePeopleSection(podcast: podcast, episode: episode),
              SoundbitesSection(podcast: podcast, episode: episode),
              const SizedBox(height: BhcSpacing.md),
              if (podcast.fundingUrl != null)
                SupportLink(podcast: podcast, inset: 0),
              EpisodeBookmarksSection(podcast: podcast, episode: episode),
              Padding(
                padding: const EdgeInsets.only(
                  top: BhcSpacing.md,
                  bottom: BhcSpacing.xs,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    l10n.episodeNotes,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ),
              EpisodeNotesText(podcast: podcast, episode: episode),
            ],
          ),
        ),
      ),
    );
  }
}

/// The progress bar and time left. The loaded episode follows the player
/// position live; any other keeps its saved position. Only this widget
/// listens to the position, so ticks do not rebuild the screen.
class _Progress extends ConsumerWidget {
  const _Progress({
    required this.podcast,
    required this.episode,
    required this.saved,
  });

  final Podcast podcast;
  final Episode episode;
  final EpisodeState saved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final live = ref.watch(
      playbackStateProvider.select((v) {
        final state = v.value;
        return isLoadedEpisode(state, podcast, episode)
            ? state!.position
            : null;
      }),
    );
    final shown = live == null
        ? saved
        : EpisodeState(position: live, played: saved.played);
    final fraction = episodeProgressFraction(episode, shown);
    final left = shown.played || shown.position <= Duration.zero
        ? null
        : timeLeftText(l10n, episode.duration, shown.position);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fraction != null) ...[
          const SizedBox(height: BhcSpacing.sm),
          EpisodeProgressBar(value: fraction),
        ],
        if (left != null)
          Padding(
            padding: const EdgeInsets.only(top: BhcSpacing.xs),
            child: Text(
              left,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ),
      ],
    );
  }
}
