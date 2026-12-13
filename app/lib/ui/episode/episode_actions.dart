import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/download_control.dart';
import '../widgets/download_request.dart';
import 'episode_notes_parts.dart' show isLoadedEpisode;
import 'transcribe_episode.dart';

/// The primary Play / Resume / Pause button of an episode and its actions
/// (play next, add to end, download, played, archive) with the download
/// status line: shared by the episode detail screen and the row that unfolds
/// inline on wide windows (T2c of `odd/tasks/adaptive-layout.md`).
///
/// Play and Resume start playback (same path as a row tap: saved position,
/// per-podcast settings) and call [onStarted] (the detail screen opens the
/// full player there); Pause only pauses.
class EpisodeActions extends ConsumerWidget {
  const EpisodeActions({
    super.key,
    required this.podcast,
    required this.episode,
    this.onStarted,
    this.inline = false,
    this.afterPlay,
    this.playKey = const ValueKey('episode-detail-play'),
  });

  /// The key of the Play button.
  final Key playKey;

  final Podcast podcast;
  final Episode episode;

  /// Called after Play or Resume starts playback.
  final VoidCallback? onStarted;

  /// Whether the Play button keeps its own width (next to [afterPlay]) instead
  /// of spanning the full width.
  final bool inline;

  /// Shown on the Play button's row when [inline].
  final Widget? afterPlay;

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

  void _primary(WidgetRef ref, {required bool loaded, required bool playing}) {
    if (playing) {
      unawaited(ref.read(episodePlayerProvider).pause());
      return;
    }
    if (loaded) {
      unawaited(ref.read(episodePlayerProvider).resume());
    } else {
      ref.read(episodeTapProvider)(podcast, episode);
    }
    onStarted?.call();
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
    // Booleans only, so position ticks do not rebuild the actions.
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
    final transcribe = ref.watch(
      transcribeActionProvider((podcast: podcast, episode: episode)),
    );
    final wait = downloadWait(download, network);
    final manager = ref.read(downloadManagerProvider);
    final states = ref.read(episodeStateRepositoryProvider);
    final started = loaded
        ? loadedStarted
        : !saved.played && saved.position > Duration.zero;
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
    final play = FilledButton.icon(
      key: playKey,
      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
      label: Text(label),
      onPressed: () => _primary(ref, loaded: loaded, playing: playing),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: BhcSpacing.md),
          child: inline
              ? Wrap(
                  spacing: BhcSpacing.md,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [play, ?afterPlay],
                )
              : SizedBox(width: double.infinity, child: play),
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
                  l10n.queueMenuRemove,
                  () => unawaited(
                    ref.read(queueRepositoryProvider).remove(podcast, episode),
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
                  () => unawaited(
                    downloadEpisode(context, ref, podcast, episode),
                  ),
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
                  onCancel: () => unawaited(manager.cancel(feed, episode.guid)),
                  onRetry: () => unawaited(manager.retry(feed, episode.guid)),
                ),
              if (transcribe.kind != TranscribeActionKind.hidden)
                TranscribeActionButton(
                  podcast: podcast,
                  episode: episode,
                  state: transcribe,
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
      ],
    );
  }
}
