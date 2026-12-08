import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/desktop_commands.dart';
import '../../domain/bookmark.dart';
import '../../domain/desktop_window.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../bookmarks/bookmark_now.dart';
import '../episode/episode_actions_menu.dart';
import '../player/player_controls.dart';
import '../player/player_cover.dart';
import '../player/transcript_card.dart' show TranscriptIconButton;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/hairline_rule.dart';
import 'command_palette.dart';
import 'shell_top_bar.dart' show shellTopBarHeight, shellTopBarLeadingInset;

/// The player-only layout (S6, T2e): the orbit ring with the artwork, title
/// and podcast, the seek bar with its times and the transport controls, and
/// one action back to the full layout. It takes the whole window, with no
/// navigation and no mini player, and scales to any size: the ring takes the
/// room the rest leaves. Escape leaves it (the shell handles system back).
class PlayerOnlyView extends ConsumerStatefulWidget {
  const PlayerOnlyView({super.key});

  /// Widest the content grows, so a big window keeps a player's proportions.
  static const double maxContentWidth = 440;

  /// Height of the strip that drags a desktop window (macOS).
  static const double dragStripHeight = 44;

  /// Largest ring, and the smallest worth drawing (below it, only the text
  /// and the controls show).
  static const double maxRing = 400;
  static const double minRing = 72;

  /// Real height of the gap, title, podcast, seek bar and transport under
  /// the ring (pinned by a test against the laid-out widgets).
  static const double controlsHeight = 160;

  /// Real extra height of the secondary row (gap, rule, speed and sleep
  /// timer). It is dropped, before the ring, when the room under the top
  /// buttons is too short for it.
  static const double secondaryHeight = 58;

  @override
  ConsumerState<PlayerOnlyView> createState() => _PlayerOnlyViewState();
}

class _PlayerOnlyViewState extends ConsumerState<PlayerOnlyView> {
  double? _dragging;

  Future<void> _showWindowMenu(DesktopWindow window) async {
    final messenger = ScaffoldMessenger.of(context);
    final text = AppLocalizations.of(context).keepOnTopWindowMenuFailed;
    if (!await window.showWindowMenu()) {
      messenger.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// A right-click on the artwork opens the episode actions, as in the Now
  /// Playing column.
  Widget _menu(PlaybackState state, Widget cover) {
    final podcast = state.podcast;
    return podcast == null
        ? cover
        : EpisodeMenuRegion(
            podcast: podcast,
            episode: state.episode!,
            child: cover,
          );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final state = ref.watch(playbackStateProvider).value ?? PlaybackState.idle;
    final episode = state.episode;
    if (episode == null) return const SizedBox.shrink();
    final player = ref.read(episodePlayerProvider);
    // Only where there is a desktop window to float (macOS, Linux); where the
    // compositor does not allow it (Wayland) the pin shows disabled, with
    // the reason.
    final window = ref.watch(desktopWindowProvider);
    final canKeepOnTop = window != null;
    final keepOnTopSupported =
        ref.watch(keepOnTopSupportedProvider).value ?? true;
    // Linux: no native title bar, so this header has the palette and Close.
    final csd = ref.watch(
      platformServicesProvider.select((s) => s.clientDecorations),
    );
    final keepOnTop = ref.watch(keepOnTopProvider);
    // macOS: the content runs under a transparent title bar with the traffic
    // lights; the top actions share its row.
    final unified = ref.watch(
      platformServicesProvider.select((s) => s.unifiedTitleBar),
    );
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
    final sleep =
        ref.watch(sleepTimerStateProvider).value ??
        ref.read(sleepTimerProvider).state;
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
            // `TitleBarInset` pads the top by the title bar on macOS: the
            // row below is that bar, so it is not padded twice.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: unified,
              child: SafeArea(
                child: Stack(
                  children: [
                    // macOS: the window has no title bar here, so the top
                    // strip drags it and a double-click does the title-bar
                    // action (the actions stay on top of it).
                    if (window != null)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: unified
                            ? shellTopBarHeight
                            : PlayerOnlyView.dragStripHeight,
                        child: GestureDetector(
                          key: const ValueKey('player-only-drag'),
                          behavior: HitTestBehavior.translucent,
                          onPanStart: (_) => unawaited(window.startDrag()),
                          onDoubleTap: () => unawaited(window.zoom()),
                        ),
                      ),
                    Column(
                      children: [
                        // The window's top-end corner, in the flow so the ring never sits
                        // under it: the transcript and bookmark actions beside the exit (always reachable,
                        // unlike the secondary row, which drops in short windows).
                        // macOS: the row is the title bar's (52 dp, centred with
                        // the traffic lights), clear of them at the start.
                        SizedBox(
                          height: unified ? shellTopBarHeight : null,
                          child: Padding(
                            padding: EdgeInsetsDirectional.only(
                              start: unified ? shellTopBarLeadingInset : 0,
                            ),
                            child: Align(
                              alignment: AlignmentDirectional.centerEnd,
                              // The window is narrow: a tooltip must wrap to fit in it.
                              child: TooltipTheme(
                                data: TooltipTheme.of(context).copyWith(
                                  constraints: const BoxConstraints(
                                    maxWidth: 240,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const TranscriptIconButton(
                                      buttonKey: ValueKey(
                                        'player-only-transcript',
                                      ),
                                    ),
                                    if (state.podcast != null)
                                      IconButton(
                                        key: const ValueKey('player-bookmark'),
                                        tooltip: l10n.bookmarkAdd,
                                        icon: const Icon(
                                          Icons.bookmark_add_outlined,
                                        ),
                                        onPressed: () => unawaited(
                                          saveBookmarkNow(context, ref),
                                        ),
                                      ),
                                    if (canKeepOnTop)
                                      IconButton(
                                        key: const ValueKey(
                                          'player-only-keep-on-top',
                                        ),
                                        tooltip: keepOnTopSupported
                                            ? l10n.shellPlayerOnlyKeepOnTop
                                            : l10n.keepOnTopWindowMenu,
                                        isSelected:
                                            keepOnTop && keepOnTopSupported,
                                        icon: const Icon(
                                          Icons.push_pin_outlined,
                                        ),
                                        selectedIcon: const Icon(
                                          Icons.push_pin,
                                        ),
                                        // Wayland: the app cannot pin itself, so the pin
                                        // opens the compositor's window menu instead.
                                        onPressed: keepOnTopSupported
                                            ? () => ref
                                                  .read(
                                                    keepOnTopProvider.notifier,
                                                  )
                                                  .toggle()
                                            : () => unawaited(
                                                _showWindowMenu(window),
                                              ),
                                      ),
                                    if (csd)
                                      IconButton(
                                        key: const ValueKey(
                                          'player-only-palette',
                                        ),
                                        tooltip: l10n.menuActions,
                                        icon: const CommandPaletteIcon(),
                                        onPressed: () => unawaited(
                                          showCommandPalette(context, ref),
                                        ),
                                      ),
                                    IconButton(
                                      key: const ValueKey('player-only-exit'),
                                      tooltip: l10n.shellPlayerOnlyExit,
                                      icon: const Icon(Icons.open_in_full),
                                      onPressed: () => ref
                                          .read(playerOnlyModeProvider.notifier)
                                          .exit(),
                                    ),
                                    if (csd && window != null)
                                      IconButton(
                                        key: const ValueKey(
                                          'player-only-close',
                                        ),
                                        tooltip: l10n.windowClose,
                                        icon: const Icon(Icons.close),
                                        onPressed: () =>
                                            unawaited(window.close()),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) {
                              final width = (box.maxWidth - 2 * BhcSpacing.md)
                                  .clamp(0.0, PlayerOnlyView.maxContentWidth);
                              // The ring grows with the room the text and controls
                              // leave (up to [maxRing]), so a full-screen window shows
                              // one centred player instead of a small ring far from
                              // its controls.
                              final showSecondary =
                                  box.maxHeight >=
                                  PlayerOnlyView.controlsHeight +
                                      PlayerOnlyView.secondaryHeight +
                                      PlayerOnlyView.minRing;
                              final ring =
                                  (box.maxHeight -
                                          PlayerOnlyView.controlsHeight -
                                          (showSecondary
                                              ? PlayerOnlyView.secondaryHeight
                                              : 0))
                                      .clamp(0.0, width)
                                      .clamp(0.0, PlayerOnlyView.maxRing);
                              return Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: BhcSpacing.md,
                                  ),
                                  child: SizedBox(
                                    width: width,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (ring >= PlayerOnlyView.minRing)
                                          SizedBox.square(
                                            dimension: ring,
                                            child: FittedBox(
                                              child: _menu(
                                                state,
                                                PlayerCover(
                                                  url:
                                                      episode.imageUrl ??
                                                      state.podcast?.imageUrl,
                                                  progress: progress,
                                                  position: state.position,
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
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        if (state.podcast != null)
                                          Text(
                                            state.podcast!.title,
                                            textAlign: TextAlign.center,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(color: colors.muted),
                                          ),
                                        PlayerSeekBar(
                                          state: state,
                                          bookmarks: [
                                            for (final b in bookmarks)
                                              b.position,
                                          ],
                                          dragging: _dragging,
                                          onDrag: (v) =>
                                              setState(() => _dragging = v),
                                          onDragEnd: (v) {
                                            setState(() => _dragging = null);
                                            player.seek(
                                              Duration(milliseconds: v.round()),
                                            );
                                          },
                                        ),
                                        PlayerTransport(state: state),
                                        if (showSecondary) ...[
                                          const SizedBox(height: BhcSpacing.sm),
                                          const HairlineRule(),
                                          PlayerSecondaryRow(
                                            speed: state.speed,
                                            sleep: sleep,
                                            podcast: state.podcast,
                                            episode: episode,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
