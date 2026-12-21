import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../episode/episode_actions_menu.dart';
import '../../domain/bookmark.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/queue_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/transcript_card.dart' show TranscriptIconButton;
import '../radio/player_favourite_button.dart';
import '../player/player_controls.dart';
import '../player/playback_error_text.dart';
import '../player/player_screen.dart';
import '../queue/queue_row.dart';
import '../queue/queue_screen.dart' show queueSummaryLine;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/episode_parts.dart' show timeLeftText;

/// The persistent Now Playing column of the large layout (S2, T2b): the
/// orbit ring with the artwork, title and podcast, the seek bar and the
/// transport controls, then Up Next with its count and total time. It shows
/// only while an episode is loaded (the shell decides) and replaces the mini
/// player there. The ring opens the full player.
///
/// Up Next rows are the queue screen's [QueueRow]s: drag handle to reorder
/// (`QueueRepository.move`), tap for the episode detail, long-press menu
/// (which includes Remove). Swipe-to-dismiss and Undo stay on the Up Next
/// screen.
class NowPlayingColumn extends ConsumerStatefulWidget {
  const NowPlayingColumn({super.key});

  /// Width of the column.
  static const double width = 300;

  /// Ring size in the column (the player's ring scaled down).
  static const double ringSize = 196;

  @override
  ConsumerState<NowPlayingColumn> createState() => _NowPlayingColumnState();
}

class _NowPlayingColumnState extends ConsumerState<NowPlayingColumn> {
  /// A long press or a right-click on the cover opens the episode actions
  /// (S9).
  Widget _menu(PlaybackState state, Widget cover) {
    final podcast = state.podcast;
    return podcast == null || state.live
        ? cover
        : EpisodeMenuRegion(
            podcast: podcast,
            episode: state.episode!,
            child: cover,
          );
  }

  double? _dragging;

  /// Opens the full player on the root navigator (the cover and the header
  /// button).
  void _openPlayer() => unawaited(
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen())),
  );

  /// The list on screen: changes at once on a drag, replaced by every
  /// emission of the repository.
  List<QueueEntry>? _local;

  Future<void> _reorder(
    int oldIndex,
    int target,
    List<QueueEntry> items,
  ) async {
    if (target == oldIndex) return;
    final list = [...items];
    list.insert(target, list.removeAt(oldIndex));
    setState(() => _local = list);
    try {
      await ref.read(queueRepositoryProvider).move(oldIndex, target);
    } finally {
      if (mounted) setState(() => _local = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final state = ref.watch(playbackStructureProvider);
    final notice = ref.watch(playbackNoticeProvider);
    final episode = state.episode;
    if (episode == null) return const SizedBox.shrink();
    final queue = _local ?? ref.watch(queueProvider).value ?? const [];
    final player = ref.read(episodePlayerProvider);
    final bookmarks = state.podcast == null || state.live
        ? const <Bookmark>[]
        : ref
                  .watch(
                    episodeBookmarksProvider((
                      state.podcast!.feedUrl,
                      episode.guid,
                    )),
                  )
                  .value ??
              const <Bookmark>[];
    Map<String, EpisodeState> statesOf(Podcast p) =>
        ref.watch(episodeStatesProvider(p.feedUrl)).value ?? const {};
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: colors.hairline)),
        ),
        child: SizedBox(
          width: NowPlayingColumn.width,
          child: SafeArea(
            left: false,
            child: CustomScrollView(
              key: const ValueKey('now-playing-column'),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    BhcSpacing.edge,
                    BhcSpacing.lg,
                    BhcSpacing.edge,
                    BhcSpacing.sm,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                l10n.playerNowPlaying,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.muted,
                                  letterSpacing: 2,
                                ),
                              ),
                            ),
                            const TranscriptIconButton(
                              buttonKey: ValueKey('now-playing-transcript'),
                              compact: true,
                              iconSize: 20,
                            ),
                            const PlayerFavouriteStationButton(
                              compact: true,
                              buttonKey: ValueKey('now-playing-station-fav'),
                            ),
                            IconButton(
                              key: const ValueKey('now-playing-open-button'),
                              tooltip: l10n.playerOpen,
                              visualDensity: VisualDensity.compact,
                              iconSize: 20,
                              icon: const Icon(Icons.open_in_new),
                              onPressed: _openPlayer,
                            ),
                            // S6: the player-only layout.
                            IconButton(
                              key: const ValueKey('player-only-enter'),
                              tooltip: l10n.shellPlayerOnlyEnter,
                              visualDensity: VisualDensity.compact,
                              iconSize: 20,
                              icon: const Icon(Icons.close_fullscreen),
                              onPressed: () => ref
                                  .read(playerOnlyModeProvider.notifier)
                                  .enter(),
                            ),
                          ],
                        ),
                        const SizedBox(height: BhcSpacing.xs),
                        Center(
                          child: Semantics(
                            button: true,
                            label: l10n.playerOpen,
                            child: _menu(
                              state,
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  key: const ValueKey('now-playing-open'),
                                  onTap: _openPlayer,
                                  child: SizedBox.square(
                                    dimension: NowPlayingColumn.ringSize,
                                    child: FittedBox(
                                      child: PlayerRing(
                                        state: state,
                                        dragging: _dragging,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: BhcSpacing.md),
                        Text(
                          displayEpisodeTitle(
                            state.podcast?.title ?? '',
                            episode.title,
                          ),
                          style: theme.textTheme.titleLarge,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (state.live && state.liveTitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              state.liveTitle!,
                              key: const ValueKey('now-playing-live-title'),
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          )
                        else if (state.podcast != null && !state.live)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Consumer(
                              builder: (context, ref, _) {
                                final left = progressLeft(
                                  state,
                                  ref.watch(playbackPositionProvider),
                                );
                                return Text(
                                  left == null
                                      ? state.podcast!.title
                                      : '${state.podcast!.title} · $left',
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                  ),
                                );
                              },
                            ),
                          ),
                        if (notice != null)
                          Padding(
                            padding: const EdgeInsets.only(top: BhcSpacing.sm),
                            child: Text(
                              playbackErrorText(l10n, notice),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        const SizedBox(height: BhcSpacing.sm),
                        PlayerSeekBar(
                          state: state,
                          bookmarks: [for (final b in bookmarks) b.position],
                          dragging: _dragging,
                          onDrag: (v) => setState(() => _dragging = v),
                          onDragEnd: (v) {
                            setState(() => _dragging = null);
                            player.seek(Duration(milliseconds: v.round()));
                          },
                        ),
                        PlayerTransport(state: state, episodeSkips: false),
                        const SizedBox(height: BhcSpacing.md),
                        const Divider(height: 1),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    BhcSpacing.edge,
                    BhcSpacing.md,
                    BhcSpacing.edge,
                    BhcSpacing.xs,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.queueTitle,
                          style: theme.textTheme.titleLarge,
                        ),
                        if (queue.isNotEmpty)
                          Text(
                            queueSummaryLine(l10n, queue, statesOf),
                            key: const ValueKey('now-playing-queue-meta'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (queue.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(BhcSpacing.edge),
                      child: Text(
                        l10n.queueEmpty,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ),
                  )
                else
                  SliverReorderableList(
                    itemCount: queue.length,
                    onReorderItem: (o, t) => unawaited(_reorder(o, t, queue)),
                    itemBuilder: (context, index) {
                      final entry = queue[index];
                      return KeyedSubtree(
                        key: ValueKey(
                          '${normalizeFeedUrl(entry.podcast.feedUrl)}|'
                          '${entry.episode.guid}',
                        ),
                        child: QueueRow(
                          entry: entry,
                          index: index,
                          onRemove: () => unawaited(
                            ref
                                .read(queueRepositoryProvider)
                                .remove(entry.podcast, entry.episode),
                          ),
                        ),
                      );
                    },
                  ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: BhcSpacing.lg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "25 min left" for the line under the title; null when the length is
  /// unknown.
  String? progressLeft(PlaybackState state, Duration position) {
    final duration = state.duration ?? state.episode?.duration;
    return timeLeftText(AppLocalizations.of(context), duration, position);
  }
}
