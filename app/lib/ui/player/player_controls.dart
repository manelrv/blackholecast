import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_player.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/sleep_timer.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_actions_menu.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import 'live_badge.dart';
import 'mini_player.dart' show PlayPauseButton;
import 'player_cover.dart';
import 'player_scrubber.dart';
import 'sleep_timer_sheet.dart';
import 'speed_sheet.dart';

/// The seek bar of the player (scrubber, slider and the two times), shared by
/// the full player and the Now Playing column. The drag state belongs to the
/// caller, which may use it elsewhere (the ring follows the thumb).
class PlayerSeekBar extends ConsumerWidget {
  const PlayerSeekBar({
    super.key,
    required this.state,
    required this.bookmarks,
    required this.dragging,
    required this.onDrag,
    required this.onDragEnd,
  });

  /// The player state without its progress (`playbackStructureProvider`):
  /// the position is watched here, so only this bar rebuilds on a tick.
  final PlaybackState state;
  final List<Duration> bookmarks;

  /// Slider value in milliseconds while the user drags; null otherwise.
  final double? dragging;
  final ValueChanged<double> onDrag;

  /// The drag ended at this value (milliseconds); the seek is done here.
  final ValueChanged<double> onDragEnd;

  /// The thumb position in milliseconds, within the duration.
  static double shownMs(PlaybackState state, double? dragging) {
    final totalMs = state.duration?.inMilliseconds.toDouble() ?? 0;
    return (dragging ?? state.position.inMilliseconds.toDouble()).clamp(
      0.0,
      totalMs,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A station has no progress and nothing to seek: it says it is live.
    if (state.live) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(child: LiveBadge()),
      );
    }
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final live = state.copyWith(position: ref.watch(playbackPositionProvider));
    final duration = state.duration;
    final totalMs = duration?.inMilliseconds.toDouble() ?? 0;
    final shown = shownMs(live, dragging);
    final style = theme.textTheme.bodySmall?.copyWith(
      fontFamily: BhcTypography.of(context).display,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: colors.muted,
    );
    return Column(
      children: [
        PlayerScrubber(
          chapters: state.chapters,
          duration: duration,
          currentIndex: live.chapterIndex,
          bookmarks: bookmarks,
          slider: Slider(
            // A different widget per interactivity: a slider that goes from
            // usable to disabled (unknown duration) while a modal sheet is
            // open must not update its semantics in place.
            key: ValueKey(totalMs > 0),
            semanticFormatterCallback: (_) => l10n.playerSeek,
            value: shown,
            max: totalMs > 0 ? totalMs : 1,
            onChanged: totalMs > 0 ? onDrag : null,
            onChangeEnd: onDragEnd,
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatDuration(Duration(milliseconds: shown.round())),
              style: style,
            ),
            Text(
              duration == null ? '--:--' : formatDuration(duration),
              style: style,
            ),
          ],
        ),
      ],
    );
  }
}

/// The transport row: skip back, play / pause, skip forward and, with
/// [episodeSkips], restart and next episode at the ends (the full player).
class PlayerTransport extends ConsumerWidget {
  const PlayerTransport({
    super.key,
    required this.state,
    this.episodeSkips = true,
  });

  /// The player state without its progress (`playbackStructureProvider`);
  /// the skips read the position when pressed.
  final PlaybackState state;
  final bool episodeSkips;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final player = ref.read(episodePlayerProvider);
    // A station: play or pause, no skips.
    if (state.live) {
      return Center(
        child: PlayPauseButton(state: state, player: player, primary: true),
      );
    }
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final hasNext = ref.watch(queueProvider).value?.isNotEmpty ?? false;
    final duration = state.duration;
    return Row(
      mainAxisAlignment: episodeSkips
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.spaceEvenly,
      children: [
        // Mirrors "Next episode" so play/pause stays centred.
        if (episodeSkips)
          IconButton(
            iconSize: 30,
            tooltip: l10n.playerRestartEpisode,
            icon: const Icon(Icons.skip_previous),
            onPressed: () =>
                unawaited(ref.read(queueAdvancerProvider).previous()),
          ),
        PlayerSkipButton(
          tooltip: l10n.playerBack(settings.skipBack),
          seconds: settings.skipBack,
          forward: false,
          onPressed: () => player.seek(
            skipBy(
              ref.read(playbackPositionProvider),
              -settings.skipBackDuration,
              duration,
            ),
          ),
        ),
        PlayPauseButton(state: state, player: player, primary: true),
        PlayerSkipButton(
          tooltip: l10n.playerForward(settings.skipForward),
          seconds: settings.skipForward,
          forward: true,
          onPressed: () => player.seek(
            skipBy(
              ref.read(playbackPositionProvider),
              settings.skipForwardDuration,
              duration,
            ),
          ),
        ),
        if (episodeSkips)
          IconButton(
            iconSize: 30,
            tooltip: l10n.playerNextEpisode,
            icon: const Icon(Icons.skip_next),
            onPressed: hasNext
                ? () => unawaited(ref.read(queueAdvancerProvider).playNext())
                : null,
          ),
      ],
    );
  }
}

/// The cover with the progress ring, the one part of the player's picture
/// that moves with the position: it watches the position itself, so the
/// rest of the player is not rebuilt by the ticks. [state] is the player
/// state without its progress (`playbackStructureProvider`).
class PlayerRing extends ConsumerWidget {
  const PlayerRing({super.key, required this.state, required this.dragging});

  final PlaybackState state;

  /// Slider value in milliseconds while the user drags; null otherwise.
  final double? dragging;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = state.copyWith(position: ref.watch(playbackPositionProvider));
    final totalMs = live.duration?.inMilliseconds.toDouble() ?? 0;
    final progress = totalMs > 0
        ? (PlayerSeekBar.shownMs(live, dragging) / totalMs).clamp(0.0, 1.0)
        : 0.0;
    return PlayerCover(
      url: state.episode?.imageUrl ?? state.podcast?.imageUrl,
      progress: progress,
      position: live.position,
    );
  }
}

/// A skip button: a plain replay/forward arrow with the seconds as a small
/// label under it (the number no longer sits on top of the arrow).
class PlayerSkipButton extends StatelessWidget {
  const PlayerSkipButton({
    super.key,
    required this.tooltip,
    required this.seconds,
    required this.forward,
    required this.onPressed,
  });

  final String tooltip;
  final int seconds;
  final bool forward;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      iconSize: 36,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.flip(
            flipX: forward,
            child: const Icon(Icons.replay, size: 32),
          ),
          ExcludeSemantics(
            child: Text(
              '$seconds',
              key: const ValueKey('skip-seconds'),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(fontSize: 11, height: 1, letterSpacing: 0),
            ),
          ),
        ],
      ),
    );
  }
}

/// Speed and sleep timer as quiet text buttons between hairlines (the full
/// player and the player-only view).
class PlayerSecondaryRow extends ConsumerWidget {
  const PlayerSecondaryRow({
    super.key,
    required this.speed,
    required this.sleep,
    this.podcast,
    this.episode,
    this.live = false,
  });

  /// A station plays: its speed is fixed, so only the sleep timer shows.
  final bool live;

  final double speed;
  final SleepTimerState sleep;

  /// The playing episode: with both, a third ⋯ button opens the shared
  /// episode actions menu for it.
  final Podcast? podcast;
  final Episode? episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final style = TextButton.styleFrom(
      foregroundColor: colors.text,
      minimumSize: const Size(0, 46),
      shape: const RoundedRectangleBorder(),
    );
    final remaining = switch (sleep) {
      SleepTimerOff() => null,
      SleepTimerCountdown(:final remaining) => l10n.sleepTimerRemaining(
        formatDuration(remaining),
      ),
      _ => l10n.sleepTimerEndOfEpisodeActive,
    };
    return Row(
      children: [
        if (!live) ...[
          Expanded(
            child: Tooltip(
              message: l10n.playerSpeed,
              child: TextButton(
                style: style,
                onPressed: () => showSpeedSheet(context),
                // Normal speed shows no value, only the icon.
                child: speed == 1.0
                    ? const Icon(Icons.speed, size: 18)
                    : Text(
                        l10n.playerSpeedValue(speed),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
          SizedBox(
            height: 24,
            child: VerticalDivider(width: 1, color: colors.hairline),
          ),
        ],
        Expanded(
          child: Tooltip(
            message: l10n.playerSleepTimer,
            child: TextButton.icon(
              style: style,
              icon: Icon(
                remaining == null ? Icons.bedtime_outlined : Icons.bedtime,
                size: 18,
              ),
              label: remaining == null
                  ? const SizedBox.shrink()
                  : Text(
                      remaining,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              onPressed: () => showSleepTimerSheet(context),
            ),
          ),
        ),
        if (podcast != null && episode != null) ...[
          SizedBox(
            height: 24,
            child: VerticalDivider(width: 1, color: colors.hairline),
          ),
          Expanded(
            child: Tooltip(
              message: l10n.playerMoreActions,
              // The button's own context, so the menu opens at the button.
              child: Builder(
                builder: (buttonContext) => TextButton(
                  key: const ValueKey('player-more'),
                  style: style,
                  onPressed: () => unawaited(
                    showEpisodeActionsMenu(
                      buttonContext,
                      ref,
                      podcast: podcast!,
                      episode: episode!,
                    ),
                  ),
                  child: const Icon(Icons.more_horiz, size: 18),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
