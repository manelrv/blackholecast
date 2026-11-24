import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/chapter.dart';
import '../../domain/episode_player.dart';
import '../../domain/podcast.dart';
import '../../domain/playback_settings.dart';
import '../../domain/sleep_timer.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../queue/queue_screen.dart';
import '../widgets/cover_image.dart';
import 'chapters_sheet.dart';
import 'mini_player.dart' show PlayPauseButton;
import 'sleep_timer_sheet.dart';
import 'speed_sheet.dart';
import 'transcript_sheet.dart';

/// Full player: cover, titles, seek bar and transport controls.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  /// Slider value in milliseconds while the user drags; null otherwise.
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(playbackStateProvider).value ?? PlaybackState.idle;
    final player = ref.read(episodePlayerProvider);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final sleep =
        ref.watch(sleepTimerStateProvider).value ??
        ref.read(sleepTimerProvider).state;
    final hasNext = ref.watch(queueProvider).value?.isNotEmpty ?? false;
    final episode = state.episode;
    final duration = state.duration;
    final totalMs = duration?.inMilliseconds.toDouble() ?? 0;
    final shownMs = (_dragging ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, totalMs);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.playerNowPlaying),
        actions: [
          if (episode != null && state.podcast != null)
            _ArchiveMenu(podcast: state.podcast!, episode: episode),
          IconButton(
            tooltip: l10n.queueOpen,
            icon: const Icon(Icons.queue_music),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const QueueScreen()),
            ),
          ),
        ],
      ),
      body: episode == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      // Scales down when a chapter row leaves less room.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: CoverImage(
                          url: episode.imageUrl ?? state.podcast?.imageUrl,
                          size: 240,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    episode.title,
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  if (state.podcast != null)
                    Text(state.podcast!.title, textAlign: TextAlign.center),
                  if (state.chapters.isNotEmpty)
                    _ChapterBar(state: state, player: player),
                  if (state.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        l10n.playerError,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  Slider(
                    // A different widget per interactivity: a slider that goes
                    // from usable to disabled (unknown duration) while a modal
                    // sheet is open must not update its semantics in place.
                    key: ValueKey(totalMs > 0),
                    semanticFormatterCallback: (_) => l10n.playerSeek,
                    value: shownMs,
                    max: totalMs > 0 ? totalMs : 1,
                    onChanged: totalMs > 0
                        ? (v) => setState(() => _dragging = v)
                        : null,
                    onChangeEnd: (v) {
                      setState(() => _dragging = null);
                      player.seek(Duration(milliseconds: v.round()));
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatDuration(Duration(milliseconds: shownMs.round())),
                      ),
                      Text(
                        duration == null ? '--:--' : formatDuration(duration),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Mirrors "Next episode" so play/pause stays centred.
                      IconButton(
                        iconSize: 36,
                        tooltip: l10n.playerRestartEpisode,
                        icon: const Icon(Icons.skip_previous),
                        onPressed: () => player.seek(Duration.zero),
                      ),
                      _SkipButton(
                        tooltip: l10n.playerBack(settings.skipBack),
                        seconds: settings.skipBack,
                        forward: false,
                        onPressed: () => player.seek(
                          skipBy(
                            state.position,
                            -settings.skipBackDuration,
                            duration,
                          ),
                        ),
                      ),
                      PlayPauseButton(state: state, player: player, size: 48),
                      _SkipButton(
                        tooltip: l10n.playerForward(settings.skipForward),
                        seconds: settings.skipForward,
                        forward: true,
                        onPressed: () => player.seek(
                          skipBy(
                            state.position,
                            settings.skipForwardDuration,
                            duration,
                          ),
                        ),
                      ),
                      IconButton(
                        iconSize: 36,
                        tooltip: l10n.playerNextEpisode,
                        icon: const Icon(Icons.skip_next),
                        onPressed: hasNext
                            ? () => unawaited(
                                ref.read(queueAdvancerProvider).playNext(),
                              )
                            : null,
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _SpeedButton(speed: state.speed),
                      IconButton(
                        tooltip: l10n.playerSleepTimer,
                        icon: Icon(
                          sleep is SleepTimerOff
                              ? Icons.bedtime_outlined
                              : Icons.bedtime,
                        ),
                        onPressed: () => showSleepTimerSheet(context),
                      ),
                      if (hasReadableTranscript(episode))
                        IconButton(
                          tooltip: l10n.playerTranscript,
                          icon: const Icon(Icons.subtitles_outlined),
                          onPressed: () => showTranscriptSheet(context),
                        ),
                    ],
                  ),
                  if (sleep is! SleepTimerOff)
                    Text(switch (sleep) {
                      SleepTimerCountdown(:final remaining) =>
                        l10n.sleepTimerRemaining(formatDuration(remaining)),
                      _ => l10n.sleepTimerEndOfEpisodeActive,
                    }, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
    );
  }
}

/// Chapter navigation (S8): previous chapter, the current chapter's name
/// (opens the chapter list) and next chapter.
class _ChapterBar extends StatelessWidget {
  const _ChapterBar({required this.state, required this.player});

  final PlaybackState state;
  final EpisodePlayer player;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final chapters = state.chapters;
    final index = state.chapterIndex;
    final next = nextChapterTarget(chapters, state.position);
    return Row(
      children: [
        IconButton(
          tooltip: l10n.playerPreviousChapter,
          icon: const Icon(Icons.keyboard_double_arrow_left),
          onPressed: () =>
              player.seek(previousChapterTarget(chapters, state.position)),
        ),
        Expanded(
          child: Tooltip(
            message: l10n.playerChapters,
            child: TextButton(
              onPressed: () => showChaptersSheet(context),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.list, size: 18),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      index < 0
                          ? l10n.playerChapters
                          : chapterLabel(l10n, chapters[index], index),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: l10n.playerNextChapter,
          icon: const Icon(Icons.keyboard_double_arrow_right),
          onPressed: next == null ? null : () => player.seek(next),
        ),
      ],
    );
  }
}

/// A skip button: a replay/forward arrow with the seconds on it.
class _SkipButton extends StatelessWidget {
  const _SkipButton({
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
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Transform.flip(
            flipX: forward,
            child: const Icon(Icons.replay, size: 36),
          ),
          ExcludeSemantics(
            child: Text(
              '$seconds',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the speed sheet; shows the speed next to the icon when it is not 1.0.
class _SpeedButton extends StatelessWidget {
  const _SpeedButton({required this.speed});

  final double speed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (speed == 1.0) {
      return IconButton(
        tooltip: l10n.playerSpeed,
        icon: const Icon(Icons.speed),
        onPressed: () => showSpeedSheet(context),
      );
    }
    return Tooltip(
      message: l10n.playerSpeed,
      child: TextButton.icon(
        icon: const Icon(Icons.speed),
        label: Text(l10n.playerSpeedValue(speed)),
        onPressed: () => showSpeedSheet(context),
      ),
    );
  }
}

/// The ⋮ menu of the episode screen: archives the playing episode, or brings
/// an archived one back (S24). Playing it never unarchives it.
class _ArchiveMenu extends ConsumerWidget {
  const _ArchiveMenu({required this.podcast, required this.episode});

  final Podcast podcast;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final archived =
        ref
            .watch(episodeStatesProvider(podcast.feedUrl))
            .value?[episode.guid]
            ?.archived ??
        false;
    return PopupMenuButton<bool>(
      tooltip: l10n.moreOptions,
      onSelected: (archive) {
        final states = ref.read(episodeStateRepositoryProvider);
        unawaited(
          archive
              ? states.archive(podcast.feedUrl, episode.guid)
              : states.unarchive(podcast.feedUrl, episode.guid),
        );
      },
      itemBuilder: (_) => [
        if (archived)
          PopupMenuItem(value: false, child: Text(l10n.episodeMenuUnarchive))
        else
          PopupMenuItem(value: true, child: Text(l10n.episodeMenuArchive)),
      ],
    );
  }
}
