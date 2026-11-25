import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/chapter.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../domain/podcast.dart';
import '../../domain/playback_settings.dart';
import '../../domain/sleep_timer.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../bookmarks/bookmark_note_sheet.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../queue/queue_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/hairline_rule.dart';
import 'chapters_sheet.dart';
import 'effects_chip.dart';
import 'mini_player.dart' show PlayPauseButton;
import 'player_cover.dart';
import 'player_scrubber.dart';
import 'sleep_timer_sheet.dart';
import 'speed_sheet.dart';
import '../episode/episode_notes_sheet.dart';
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

  /// Saves a bookmark at the current position right away; the snack bar
  /// offers a note, which can also be added later.
  Future<void> _bookmark() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // The root navigator outlives this screen: the action still works after
    // the player was closed.
    final sheetContext = Navigator.of(context, rootNavigator: true).context;
    final Bookmark? saved;
    try {
      saved = await ref.read(bookmarkNowProvider)();
    } on InvalidBookmarkException {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.bookmarkCouldNotSave)));
      return;
    }
    if (saved == null) return;
    final bookmark = saved;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.bookmarkSaved(formatDuration(bookmark.position))),
          action: SnackBarAction(
            label: l10n.bookmarkAddNote,
            onPressed: () {
              if (sheetContext.mounted) {
                unawaited(showBookmarkNoteSheet(sheetContext, bookmark));
              }
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(playbackStateProvider).value ?? PlaybackState.idle;
    final bookmarks = state.episode == null || state.podcast == null
        ? const <Bookmark>[]
        : ref
                  .watch(
                    episodeBookmarksProvider((
                      state.podcast!.feedUrl,
                      state.episode!.guid,
                    )),
                  )
                  .value ??
              const <Bookmark>[];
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
    final colors = BhcColors.of(context);
    final progress = totalMs > 0 ? (shownMs / totalMs).clamp(0.0, 1.0) : 0.0;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n.playerNowPlaying,
          style: theme.textTheme.titleMedium?.copyWith(
            letterSpacing: 0.4,
            color: colors.muted,
          ),
        ),
        actions: [
          if (episode != null && state.podcast != null)
            IconButton(
              key: const ValueKey('player-bookmark'),
              tooltip: l10n.bookmarkAdd,
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: () => unawaited(_bookmark()),
            ),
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
          : PlayerGlow(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BhcSpacing.edge,
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: Center(
                        // Scales down when a chapter row leaves less room.
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: PlayerCover(
                            url: episode.imageUrl ?? state.podcast?.imageUrl,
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
                      style: theme.textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (state.podcast != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          state.podcast!.title,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ),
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
                    PlayerScrubber(
                      chapters: state.chapters,
                      duration: duration,
                      currentIndex: state.chapterIndex,
                      bookmarks: [for (final b in bookmarks) b.position],
                      slider: Slider(
                        // A different widget per interactivity: a slider that
                        // goes from usable to disabled (unknown duration)
                        // while a modal sheet is open must not update its
                        // semantics in place.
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
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          formatDuration(
                            Duration(milliseconds: shownMs.round()),
                          ),
                          style: _timeStyle(theme, colors),
                        ),
                        Text(
                          duration == null ? '--:--' : formatDuration(duration),
                          style: _timeStyle(theme, colors),
                        ),
                      ],
                    ),
                    const SizedBox(height: BhcSpacing.sm),
                    _controls(l10n, state, player, settings, hasNext),
                    if (hasEpisodeNotes(episode) || bookmarks.isNotEmpty)
                      _SheetCard(
                        key: const ValueKey('notes-card'),
                        label: l10n.episodeNotes,
                        onTap: () => showEpisodeNotesSheet(
                          context,
                          state.podcast!,
                          episode,
                        ),
                      ),
                    if (hasReadableTranscript(episode))
                      _SheetCard(
                        key: const ValueKey('transcript-card'),
                        label: l10n.playerTranscript,
                        onTap: () => showTranscriptSheet(context),
                      ),
                    const EffectsChip(),
                    const SizedBox(height: BhcSpacing.sm),
                    const HairlineRule(),
                    _SecondaryRow(speed: state.speed, sleep: sleep),
                  ],
                ),
              ),
            ),
    );
  }

  TextStyle? _timeStyle(ThemeData theme, BhcColors colors) =>
      theme.textTheme.bodySmall?.copyWith(
        fontFamily: BhcType.display,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: colors.muted,
      );

  Widget _controls(
    AppLocalizations l10n,
    PlaybackState state,
    EpisodePlayer player,
    PlaybackSettings settings,
    bool hasNext,
  ) {
    final duration = state.duration;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Mirrors "Next episode" so play/pause stays centred.
        IconButton(
          iconSize: 30,
          tooltip: l10n.playerRestartEpisode,
          icon: const Icon(Icons.skip_previous),
          onPressed: () => player.seek(Duration.zero),
        ),
        _SkipButton(
          tooltip: l10n.playerBack(settings.skipBack),
          seconds: settings.skipBack,
          forward: false,
          onPressed: () => player.seek(
            skipBy(state.position, -settings.skipBackDuration, duration),
          ),
        ),
        PlayPauseButton(state: state, player: player, primary: true),
        _SkipButton(
          tooltip: l10n.playerForward(settings.skipForward),
          seconds: settings.skipForward,
          forward: true,
          onPressed: () => player.seek(
            skipBy(state.position, settings.skipForwardDuration, duration),
          ),
        ),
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

/// Affordance of a sheet (notes, transcript): a quiet card that opens it.
class _SheetCard extends StatelessWidget {
  const _SheetCard({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Tooltip(
        message: label,
        child: Material(
          color: colors.text.withValues(alpha: 0.03),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BhcRadius.card),
            side: BorderSide(color: colors.hairline),
          ),
          child: InkWell(
            customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(BhcRadius.card),
            ),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BhcSpacing.md + 2,
                vertical: BhcSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: text.titleLarge?.copyWith(fontSize: 14.5),
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 18, color: colors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Speed and sleep timer as quiet text buttons between hairlines.
class _SecondaryRow extends StatelessWidget {
  const _SecondaryRow({required this.speed, required this.sleep});

  final double speed;
  final SleepTimerState sleep;

  @override
  Widget build(BuildContext context) {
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
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
            ),
          ),
        ),
        SizedBox(
          height: 24,
          child: VerticalDivider(width: 1, color: colors.hairline),
        ),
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
      ],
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
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontSize: 15),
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

/// A skip button: a plain replay/forward arrow with the seconds as a small
/// label under it (the number no longer sits on top of the arrow).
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
