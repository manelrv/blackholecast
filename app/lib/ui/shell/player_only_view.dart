import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/player_controls.dart';
import '../player/player_cover.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The player-only layout (S6, T2e): the orbit ring with the artwork, title
/// and podcast, the seek bar with its times and the transport controls, and
/// one action back to the full layout. It takes the whole window, with no
/// navigation and no mini player, and scales to any size: the ring takes the
/// room the rest leaves. Escape leaves it (the shell handles system back).
class PlayerOnlyView extends ConsumerStatefulWidget {
  const PlayerOnlyView({super.key});

  /// Widest the content grows, so a big window keeps a player's proportions.
  static const double maxContentWidth = 440;

  @override
  ConsumerState<PlayerOnlyView> createState() => _PlayerOnlyViewState();
}

class _PlayerOnlyViewState extends ConsumerState<PlayerOnlyView> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final state = ref.watch(playbackStateProvider).value ?? PlaybackState.idle;
    final episode = state.episode;
    if (episode == null) return const SizedBox.shrink();
    final player = ref.read(episodePlayerProvider);
    final bookmarks = state.podcast == null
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
    final totalMs = state.duration?.inMilliseconds.toDouble() ?? 0;
    final progress = totalMs > 0
        ? (PlayerSeekBar.shownMs(state, _dragging) / totalMs).clamp(0.0, 1.0)
        : 0.0;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            ref.read(playerOnlyModeProvider.notifier).exit(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: const ValueKey('player-only'),
          body: PlayerGlow(
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: PlayerOnlyView.maxContentWidth,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BhcSpacing.md,
                    ),
                    child: Column(
                      children: [
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: IconButton(
                            key: const ValueKey('player-only-exit'),
                            tooltip: l10n.shellPlayerOnlyExit,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.open_in_full),
                            onPressed: () => ref
                                .read(playerOnlyModeProvider.notifier)
                                .exit(),
                          ),
                        ),
                        Expanded(
                          child: Center(
                            // The ring scales down to the room left.
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: PlayerCover(
                                url:
                                    episode.imageUrl ?? state.podcast?.imageUrl,
                                progress: progress,
                                position: state.position,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          displayEpisodeTitle(
                            state.podcast?.title ?? '',
                            episode.title,
                          ),
                          style: theme.textTheme.titleLarge,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (state.podcast != null)
                          Text(
                            state.podcast!.title,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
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
                        const SizedBox(height: BhcSpacing.sm),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
