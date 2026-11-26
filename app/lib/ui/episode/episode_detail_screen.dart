import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/player_screen.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_control.dart';
import '../widgets/episode_parts.dart';
import '../widgets/support_link.dart';
import 'episode_notes_parts.dart';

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

  void _primary(
    BuildContext context,
    WidgetRef ref, {
    required bool loaded,
    required bool playing,
  }) {
    if (playing) {
      unawaited(ref.read(episodePlayerProvider).pause());
      return;
    }
    if (loaded) {
      unawaited(ref.read(episodePlayerProvider).resume());
    } else {
      ref.read(episodeTapProvider)(podcast, episode);
    }
    _openPlayer(context);
  }

  Future<void> _queue(
    BuildContext context,
    WidgetRef ref, {
    required bool next,
  }) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final queue = ref.read(queueRepositoryProvider);
    await (next
        ? queue.playNext(podcast, episode)
        : queue.addLast(podcast, episode));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(next ? l10n.queueAddedNext : l10n.queueAddedLast),
        ),
      );
  }

  Widget _action(IconData icon, String label, VoidCallback onPressed) =>
      OutlinedButton.icon(
        icon: Icon(icon, size: 18),
        label: Text(label),
        onPressed: onPressed,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final feed = podcast.feedUrl;
    // Booleans only, so position ticks do not rebuild the screen.
    final (loaded, playing, loadedStarted) = ref.watch(
      playbackStateProvider.select((v) {
        final state = v.value;
        final isLoaded = isLoadedEpisode(state, podcast, episode);
        return (
          isLoaded,
          isLoaded && state!.playing,
          isLoaded && state!.position > Duration.zero,
        );
      }),
    );
    final saved =
        ref.watch(episodeStatesProvider(feed)).value?[episode.guid] ??
        const EpisodeState();
    final queued = (ref.watch(queueProvider).value ?? const []).any(
      (e) =>
          e.episode.guid == episode.guid &&
          normalizeFeedUrl(e.podcast.feedUrl) == normalizeFeedUrl(feed),
    );
    final download = ref
        .watch(podcastDownloadsProvider(feed))
        .value?[episode.guid];
    final network = ref.watch(networkTypeProvider).value;
    final wait = downloadWait(download, network);
    final manager = ref.read(downloadManagerProvider);
    final states = ref.read(episodeStateRepositoryProvider);
    final started = loaded
        ? loadedStarted
        : !saved.played && saved.position > Duration.zero;
    final length = episode.duration;
    final meta = [
      if (episode.publishedAt != null) l10n.episodeDate(episode.publishedAt!),
      if (length != null && length > Duration.zero) episodeLength(l10n, length),
    ].join(' · ');
    final status = downloadStatusText(
      l10n,
      download,
      progress: true,
      wait: wait,
    );
    final inFlight =
        download != null && download.status != DownloadStatus.downloaded;
    final String label;
    if (playing) {
      label = l10n.playerPause;
    } else {
      label = started ? l10n.episodeNotesResume : l10n.playerPlay;
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.episodeDetailTitle)),
      body: SingleChildScrollView(
        padding: const EdgeInsetsDirectional.fromSTEB(
          BhcSpacing.edge,
          BhcSpacing.sm,
          BhcSpacing.edge,
          BhcSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: CoverImage(
                url: episode.imageUrl ?? podcast.imageUrl,
                size: 160,
                radius: BhcRadius.card,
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
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            _Progress(podcast: podcast, episode: episode, saved: saved),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: BhcSpacing.md),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('episode-detail-play'),
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  label: Text(label),
                  onPressed: () =>
                      _primary(context, ref, loaded: loaded, playing: playing),
                ),
              ),
            ),
            Semantics(
              container: true,
              child: Wrap(
                spacing: BhcSpacing.sm,
                runSpacing: BhcSpacing.sm,
                children: [
                  // S3: the episode that plays is not in the queue, and
                  // cannot be queued.
                  if (!loaded && queued)
                    _action(
                      Icons.remove_circle_outline,
                      l10n.episodeDetailRemoveFromUpNext,
                      () => unawaited(
                        ref
                            .read(queueRepositoryProvider)
                            .remove(podcast, episode),
                      ),
                    ),
                  if (!loaded && !queued) ...[
                    _action(
                      Icons.playlist_play,
                      l10n.episodeMenuPlayNext,
                      () => unawaited(_queue(context, ref, next: true)),
                    ),
                    _action(
                      Icons.playlist_add,
                      l10n.episodeMenuAddLast,
                      () => unawaited(_queue(context, ref, next: false)),
                    ),
                  ],
                  if (download == null)
                    _action(
                      Icons.download_outlined,
                      l10n.episodeDownload,
                      () => unawaited(manager.enqueue(podcast, episode)),
                    ),
                  if (download?.status == DownloadStatus.downloaded)
                    _action(
                      Icons.delete_outline,
                      l10n.episodeMenuDeleteDownload,
                      () => unawaited(manager.delete(feed, episode.guid)),
                    ),
                  if (inFlight)
                    DownloadControl(
                      download: download,
                      wait: wait,
                      onDownload: () {},
                      onCancel: () =>
                          unawaited(manager.cancel(feed, episode.guid)),
                      onRetry: () =>
                          unawaited(manager.retry(feed, episode.guid)),
                    ),
                  if (saved.played)
                    _action(
                      Icons.radio_button_unchecked,
                      l10n.episodeMenuMarkUnplayed,
                      () => unawaited(states.markUnplayed(feed, episode.guid)),
                    )
                  else
                    _action(
                      Icons.check_circle_outline,
                      l10n.episodeMenuMarkPlayed,
                      () => unawaited(states.markPlayed(feed, episode.guid)),
                    ),
                  if (saved.archived)
                    _action(
                      Icons.unarchive_outlined,
                      l10n.episodeMenuUnarchive,
                      () => unawaited(states.unarchive(feed, episode.guid)),
                    )
                  else
                    _action(
                      Icons.archive_outlined,
                      l10n.episodeMenuArchive,
                      () => unawaited(states.archive(feed, episode.guid)),
                    ),
                ],
              ),
            ),
            if (status != null)
              Padding(
                padding: const EdgeInsets.only(top: BhcSpacing.xs),
                child: Text(
                  status,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: download?.status == DownloadStatus.failed
                        ? theme.colorScheme.error
                        : colors.muted,
                  ),
                ),
              ),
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
