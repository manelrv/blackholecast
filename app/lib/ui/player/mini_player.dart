import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../episode/episode_actions_menu.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../queue/queue_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_effects.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/hairline_rule.dart';
import 'player_screen.dart';
import 'playback_error_text.dart';

/// Compact player for the bottom of a screen; empty while nothing is loaded.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  /// A long press or a right-click on the bar opens the episode actions (S9).
  Widget _menu(PlaybackState state, Widget bar) {
    final podcast = state.podcast;
    return podcast == null
        ? bar
        : EpisodeMenuRegion(
            podcast: podcast,
            episode: state.episode!,
            child: bar,
          );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playbackStructureProvider);
    final episode = state.episode;
    if (episode == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final player = ref.read(episodePlayerProvider);
    final notice = ref.watch(playbackNoticeProvider);
    final subtitle = notice != null
        ? playbackErrorText(l10n, notice)
        : state.podcast?.title ?? '';
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final shapes = BhcShapes.of(context);
    // The bar is a full-width strip (square in standard); a chamfered theme
    // cuts its corners like any other box.
    final cut = shapes.corner == BhcCorner.chamfer;
    return Material(
      color: colors.raised,
      shape: cut ? shapes.border(shapes.mini) : null,
      clipBehavior: cut ? Clip.antiAlias : Clip.none,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const HairlineRule(),
            _menu(
              state,
              Semantics(
                button: true,
                label: l10n.playerOpen,
                child: InkWell(
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const PlayerScreen()),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        CoverImage(
                          url: episode.imageUrl ?? state.podcast?.imageUrl,
                          size: 40,
                          radius: BhcShapes.of(context).row,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayEpisodeTitle(
                                  state.podcast?.title ?? '',
                                  episode.title,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontSize: 15,
                                  height: 20 / 15,
                                ),
                              ),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (state.speed != 1.0)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              l10n.playerSpeedValue(state.speed),
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: l10n.queueOpen,
                          icon: const Icon(Icons.queue_music),
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => const QueueScreen(),
                            ),
                          ),
                        ),
                        PlayPauseButton(state: state, player: player),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _MiniProgress(duration: state.duration),
          ],
        ),
      ),
    );
  }
}

/// The bar under the mini player: the one part of it that follows the
/// position, so the ticks rebuild this and not the whole player.
class _MiniProgress extends ConsumerWidget {
  const _MiniProgress({required this.duration});

  final Duration? duration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playbackPositionProvider);
    final total = duration;
    final progress = total == null || total.inMilliseconds == 0
        ? 0.0
        : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    return LinearProgressIndicator(value: progress, minHeight: 2);
  }
}

/// Play/pause button, or a progress indicator while the episode loads.
///
/// Seeking causes brief buffering; the indicator only appears when loading
/// lasts longer than [spinnerDelay], so short buffering does not flash.
class PlayPauseButton extends StatefulWidget {
  const PlayPauseButton({
    super.key,
    required this.state,
    required this.player,
    this.size = 24,
    this.primary = false,
  });

  static const spinnerDelay = Duration(milliseconds: 400);

  final PlaybackState state;
  final EpisodePlayer player;
  final double size;

  /// The player's one primary action: an amber filled circle (70 px; a square
  /// when the theme's hero is one) with a glow, instead of the quiet icon button of the mini player.
  final bool primary;

  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton> {
  Timer? _timer;
  bool _showSpinner = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(PlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.loading != widget.state.loading) _sync();
  }

  void _sync() {
    _timer?.cancel();
    _timer = null;
    if (!widget.state.loading) {
      _showSpinner = false;
      return;
    }
    _timer = Timer(PlayPauseButton.spinnerDelay, () {
      if (mounted) setState(() => _showSpinner = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = widget.state;
    final size = widget.size;
    final player = widget.player;
    // Same box for both states, so the screen never jumps.
    final dimension = widget.primary
        ? primaryDimension
        : math.max(size + 16, kMinInteractiveDimension);
    return SizedBox.square(
      dimension: dimension,
      child: state.loading && _showSpinner
          ? Center(
              child: SizedBox.square(
                dimension: size,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: l10n.playerLoading,
                ),
              ),
            )
          : widget.primary
          ? _primaryButton(context, l10n)
          : IconButton(
              iconSize: size,
              tooltip: state.playing ? l10n.playerPause : l10n.playerPlay,
              icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
              onPressed: state.playing ? player.pause : player.resume,
            ),
    );
  }

  Widget _primaryButton(BuildContext context, AppLocalizations l10n) {
    final playing = widget.state.playing;
    final amber = BhcColors.of(context).ring;
    final shapes = BhcShapes.of(context);
    final circle = shapes.hero == BhcHero.circle;
    final shadows = BhcEffects.of(context).playButtonShadow.boxShadows(amber);
    return Tooltip(
      message: playing ? l10n.playerPause : l10n.playerPlay,
      child: DecoratedBox(
        decoration: circle
            ? BoxDecoration(shape: BoxShape.circle, boxShadow: shadows)
            : shapes.decoration(shapes.heroRadius, shadows: shadows),
        child: FilledButton(
          style: FilledButton.styleFrom(
            shape: circle
                ? const CircleBorder()
                : shapes.border(shapes.heroRadius),
            padding: EdgeInsets.zero,
            fixedSize: const Size.square(primaryDimension),
          ),
          onPressed: playing ? widget.player.pause : widget.player.resume,
          child: Icon(playing ? Icons.pause : Icons.play_arrow, size: 30),
        ),
      ),
    );
  }
}

/// Diameter of the primary play button.
const double primaryDimension = 70;
