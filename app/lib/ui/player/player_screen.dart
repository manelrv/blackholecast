import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/title_bar_inset.dart' show TitleBarScope;
import '../../domain/bookmark.dart';
import '../../domain/chapter.dart';
import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../bookmarks/bookmark_now.dart';
import '../podcast/podcast_screen.dart';
import '../queue/queue_screen.dart';
import '../shell/player_only_view.dart' show PlayerOnlyView;
import '../shell/shell_open.dart';
import '../shell/window_size.dart' show WindowSizeClass;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../radio/player_favourite_button.dart';
import '../share/share_button.dart';
import '../widgets/hairline_rule.dart';
import 'chapters_sheet.dart';
import 'effects_chip.dart';
import 'playback_error_text.dart';
import 'player_cover.dart';
import 'player_controls.dart';
import '../episode/episode_detail_screen.dart';
import '../episode/ivoox_preview_notice.dart';
import '../episode/episode_notes_parts.dart' show hasEpisodeNotes;
import 'transcript_card.dart';
import 'transcript_entry.dart';
import 'transcript_sheet.dart';
import '../widgets/bhc_app_bar.dart';

/// Full player: cover, titles, seek bar and transport controls.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  /// Widest the content column grows on wide windows (the app bar keeps the
  /// full width).
  static const double maxContentWidth = 600;

  /// Largest ring on a large window (a phone keeps the 296 dp artboard
  /// size).
  static const double maxRing = 400;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  /// Slider value in milliseconds while the user drags; null otherwise.
  double? _dragging;

  /// Closes the player and opens [podcast] on the shell's current tab, so
  /// the tab bar, the mini player and the play-start notice stay visible
  /// (the player may sit on the root navigator or on a tab's). The current
  /// tab keeps the user's place; the podcast stacks on it and Back returns.
  ///
  /// The pop starts first: when the shell then closes the player itself
  /// (root navigator), the pending pop sees another last route and does
  /// nothing, so it never reaches the shell as a Back.
  void _openPodcast(Podcast podcast) {
    unawaited(Navigator.of(context).maybePop());
    ref
        .read(shellOpenProvider.notifier)
        .open(ShellOpenTab.current, (_) => PodcastScreen(podcast: podcast));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(playbackStructureProvider);
    final notice = ref.watch(playbackNoticeProvider);
    final bookmarks =
        state.episode == null || state.podcast == null || state.live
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
    final sleep =
        ref.watch(sleepTimerStateProvider).value ??
        ref.read(sleepTimerProvider).state;
    final episode = state.episode;
    final entry = ref.watch(transcriptEntryProvider);
    final colors = BhcColors.of(context);
    final cover = PlayerRing(state: state, dragging: _dragging);
    // From medium windows up (not a phone): cover, title and controls as one
    // centred block.
    final large =
        MediaQuery.sizeOf(context).width >= WindowSizeClass.compactMax;
    // macOS, above the shell: the bar is the title bar and the glow reaches
    // the top of the window behind it.
    return Scaffold(
      extendBodyBehindAppBar: TitleBarScope.inRowOf(context),
      appBar: BhcAppBar(
        transparent: true,
        title: Text(
          l10n.playerNowPlaying,
          style: theme.textTheme.titleMedium?.copyWith(
            letterSpacing: 0.4,
            color: colors.muted,
          ),
        ),
        actions: [
          // S6: from medium windows up, the player-only layout.
          if (episode != null &&
              MediaQuery.sizeOf(context).width >= WindowSizeClass.compactMax)
            IconButton(
              key: const ValueKey('player-only-enter'),
              tooltip: l10n.shellPlayerOnlyEnter,
              icon: const Icon(Icons.close_fullscreen),
              onPressed: () =>
                  ref.read(playerOnlyModeProvider.notifier).enter(),
            ),
          if (episode != null && state.podcast != null && !state.live)
            IconButton(
              key: const ValueKey('player-bookmark'),
              tooltip: l10n.bookmarkAdd,
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: () => unawaited(saveBookmarkNow(context, ref)),
            ),
          const PlayerFavouriteStationButton(),
          const PlayerShareButton(),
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
              // The glow runs behind the bar; the content starts below it
              // (the body's top padding is the bar's height behind a bar
              // that is extended over the body, and 0 otherwise; the bottom
              // padding keeps the controls above the system bar).
              child: Builder(
                builder: (bodyContext) => Padding(
                  padding: EdgeInsets.fromLTRB(
                    BhcSpacing.edge,
                    MediaQuery.paddingOf(bodyContext).top,
                    BhcSpacing.edge,
                    // The Scaffold leaves the body's bottom inset alone: on
                    // Android (edge to edge from targetSdk 35) and iOS the
                    // system navigation bar / home indicator would cover
                    // the bottom row.
                    MediaQuery.paddingOf(bodyContext).bottom,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: PlayerScreen.maxContentWidth,
                      ),
                      child: Column(
                        // A large window shows one centred block (the ring
                        // takes the room the rest leaves, up to [maxRing]);
                        // a phone keeps the ring centred in the free room,
                        // with the controls at the bottom.
                        mainAxisSize: large
                            ? MainAxisSize.min
                            : MainAxisSize.max,
                        children: [
                          if (large)
                            Flexible(
                              child: LayoutBuilder(
                                builder: (context, box) {
                                  final ring = math.max(
                                    0.0,
                                    math.min(
                                      math.min(box.maxHeight, box.maxWidth),
                                      PlayerScreen.maxRing,
                                    ),
                                  );
                                  // Too small to be of use: no ring, the
                                  // room goes to the title and controls.
                                  if (ring < PlayerOnlyView.minRing) {
                                    return const SizedBox.shrink();
                                  }
                                  return SizedBox.square(
                                    dimension: ring,
                                    child: FittedBox(child: cover),
                                  );
                                },
                              ),
                            )
                          else
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, box) =>
                                    // As in the large layout: below the
                                    // compact player's minimum, no ring.
                                    math.min(box.maxHeight, box.maxWidth) <
                                        PlayerOnlyView.minRing
                                    ? const SizedBox.shrink()
                                    : Center(
                                        // Scales down when a chapter row
                                        // leaves less room.
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: cover,
                                        ),
                                      ),
                              ),
                            ),
                          if (large) const SizedBox(height: BhcSpacing.md),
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
                          // A station: what the stream says is playing, where
                          // an episode has its podcast.
                          if (state.live && state.liveTitle != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: BhcSpacing.sm,
                              ),
                              child: Text(
                                state.liveTitle!,
                                key: const ValueKey('player-live-title'),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                            ),
                          if (state.podcast != null && !state.live)
                            Semantics(
                              button: true,
                              label: l10n.episodeDetailOpenPodcast(
                                state.podcast!.title,
                              ),
                              excludeSemantics: true,
                              child: InkWell(
                                key: const ValueKey('player-podcast'),
                                customBorder: BhcShapes.of(context)
                                    .border(BhcShapes.of(context).row),
                                onTap: () => _openPodcast(state.podcast!),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 48,
                                  ),
                                  child: Center(
                                    child: Text(
                                      state.podcast!.title,
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: colors.muted),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (state.podcast != null && !state.live)
                            IvooxPreviewNotice(
                              podcast: state.podcast!,
                              episode: episode,
                            ),
                          if (state.chapters.isNotEmpty)
                            _ChapterBar(state: state, player: player),
                          if (notice != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                playbackErrorText(l10n, notice),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: theme.colorScheme.error,
                                ),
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
                          const SizedBox(height: BhcSpacing.sm),
                          PlayerTransport(state: state),
                          if (!state.live &&
                              (hasEpisodeNotes(episode) ||
                                  bookmarks.isNotEmpty))
                            _SheetCard(
                              key: const ValueKey('notes-card'),
                              label: l10n.episodeMenuDetails,
                              onTap: () => openEpisodeDetail(
                                context,
                                state.podcast!,
                                episode,
                              ),
                            ),
                          if (entry.kind == TranscriptEntryKind.transcript)
                            _SheetCard(
                              key: const ValueKey('transcript-card'),
                              label: l10n.playerTranscript,
                              onTap: () => showTranscriptSheet(context),
                            )
                          else if (entry.kind != TranscriptEntryKind.none)
                            TranscriptActionCard(entry: entry),
                          const EffectsChip(),
                          const SizedBox(height: BhcSpacing.sm),
                          const HairlineRule(),
                          PlayerSecondaryRow(
                            speed: state.speed,
                            sleep: sleep,
                            live: state.live,
                            podcast: state.live ? null : state.podcast,
                            episode: state.live ? null : episode,
                          ),
                          if (large) const SizedBox(height: BhcSpacing.lg),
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
          shape: BhcShapes.of(context).border(
            BhcShapes.of(context).card,
            side: BorderSide(color: colors.hairline),
          ),
          child: InkWell(
            customBorder: BhcShapes.of(context)
                .border(BhcShapes.of(context).card),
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

/// Chapter navigation (S8): previous chapter, the current chapter's name
/// (opens the chapter list) and next chapter.
class _ChapterBar extends ConsumerWidget {
  const _ChapterBar({required this.state, required this.player});

  /// The player state without its progress: the chapter and the next
  /// target are selected from the live state, so this bar rebuilds only
  /// when the chapter changes, not on every position tick.
  final PlaybackState state;
  final EpisodePlayer player;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final chapters = state.chapters;
    final (index, next) = ref.watch(
      playbackStateProvider.select((s) {
        final live = s.value;
        if (live == null) return (-1, null);
        return (live.chapterIndex, nextChapterTarget(chapters, live.position));
      }),
    );
    return Row(
      children: [
        IconButton(
          tooltip: l10n.playerPreviousChapter,
          icon: const Icon(Icons.keyboard_double_arrow_left),
          onPressed: () => player.seek(
            previousChapterTarget(chapters, ref.read(playbackPositionProvider)),
          ),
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
