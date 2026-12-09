import 'dart:async';

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_actions_menu.dart';
import '../episode/episode_notes_parts.dart' show isLoadedEpisode;
import '../episode/transcribe_episode.dart';
import '../history/history_screen.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';

enum _CardAction { markPlayed, archive, transcribe }

/// The "Continue listening" block at the top of the library (S24, S4): the
/// most recent started, unfinished, unarchived episode as a hero card, then the
/// rest (up to nine) as a row of smaller cards, ending in a "See all" card
/// that opens the History screen. Nothing when there are none.
class ContinueListeningRow extends ConsumerWidget {
  /// [clock] is handed to the History screen the "See all" card opens.
  const ContinueListeningRow({super.key, this.clock = DateTime.now});

  final DateTime Function() clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(continueListeningProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final hero = items.first;
    final rest = items.skip(1).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.lg,
            BhcSpacing.edge,
            BhcSpacing.md,
          ),
          child: Text(
            l10n.continueListeningTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: ContinueListeningHero(
            key: ValueKey('${hero.podcast.feedUrl}\n${hero.episode.guid}'),
            podcast: hero.podcast,
            episode: hero.episode,
            position: hero.position,
          ),
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: BhcSpacing.lg),
          // A scrolling Row, not a fixed-height ListView: the row is exactly
          // as tall as its cards at any text size (at most nine cards, so
          // nothing needs to be built lazily).
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, item) in rest.indexed) ...[
                  if (i > 0) const SizedBox(width: BhcSpacing.md),
                  ContinueListeningCard(
                    key: ValueKey(
                      '${item.podcast.feedUrl}\n${item.episode.guid}',
                    ),
                    podcast: item.podcast,
                    episode: item.episode,
                    position: item.position,
                  ),
                ],
                const SizedBox(width: BhcSpacing.md),
                _SeeAllCard(clock: clock),
              ],
            ),
          ),
        ],
        const SizedBox(height: BhcSpacing.sm),
      ],
    );
  }
}

/// The last card of the carousel: opens the full History screen.
class _SeeAllCard extends StatelessWidget {
  const _SeeAllCard({required this.clock});

  final DateTime Function() clock;

  void _open(BuildContext context) => unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => HistoryScreen(clock: clock)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    return SizedBox(
      key: const ValueKey('continue-see-all'),
      width: ContinueListeningCard.cover,
      height: ContinueListeningCard.cover,
      child: Semantics(
        button: true,
        label: l10n.continueListeningSeeAll,
        child: InkWell(
          customBorder: BhcShapes.of(context)
              .border(BhcShapes.of(context).tile),
          onTap: () => _open(context),
          child: Ink(
            decoration: BhcShapes.of(context).decoration(
              BhcShapes.of(context).tile,
              side: BorderSide(color: colors.ringTrack),
            ),
            child: ExcludeSemantics(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.history),
                  const SizedBox(height: 6),
                  Text(
                    l10n.continueListeningSeeAll,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fraction listened, or null when the episode has no known length.
double? _fraction(Episode episode, Duration position) {
  final duration = episode.duration;
  if (duration == null || duration <= Duration.zero) return null;
  return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
}

/// "1 h 56 min" / "12 min" / "< 1 min" when the length is known, otherwise
/// what was listened.
String _timeText(AppLocalizations l10n, Episode episode, Duration position) {
  final duration = episode.duration;
  if (_fraction(episode, position) == null) {
    return l10n.episodeListened(formatDuration(position));
  }
  final parts = remainingParts(duration! - position);
  return l10n.libraryTimeLeft(parts.hours, parts.minutes);
}

/// Thin linear progress: amber fill on the ring-track token.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      label: l10n.episodeProgress,
      value: '${(value * 100).round()}%',
      child: ExcludeSemantics(
        child: LinearProgressIndicator(
          value: value,
          minHeight: 3,
          borderRadius: BorderRadius.circular(BhcShapes.of(context).bar),
          color: Theme.of(context).colorScheme.primary,
          backgroundColor: BhcColors.of(context).ringTrack,
        ),
      ),
    );
  }
}

/// Tap resumes the episode; a long press opens Mark played / Archive. The same
/// two actions are exposed as custom semantics actions, so there is no visible
/// menu button over the cover and screen readers still reach them.
class _EpisodeCardShell extends ConsumerWidget {
  const _EpisodeCardShell({
    required this.podcast,
    required this.episode,
    required this.child,
  });

  final Podcast podcast;
  final Episode episode;
  final Widget child;

  Future<void> _run(BuildContext context, WidgetRef ref, _CardAction action) {
    final states = ref.read(episodeStateRepositoryProvider);
    final feed = podcast.feedUrl;
    final guid = episode.guid;
    return switch (action) {
      _CardAction.markPlayed => states.markPlayed(feed, guid),
      _CardAction.archive => states.archive(feed, guid),
      _CardAction.transcribe => transcribeEpisode(
        context,
        ref,
        podcast,
        episode,
      ),
    };
  }

  Future<void> _showMenu(BuildContext context, WidgetRef ref, {Offset? at}) =>
      showEpisodeActionsMenu(
        context,
        ref,
        podcast: podcast,
        episode: episode,
        at: at,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: l10n.episodeMenuMarkPlayed): () =>
            unawaited(_run(context, ref, _CardAction.markPlayed)),
        CustomSemanticsAction(label: l10n.episodeMenuArchive): () =>
            unawaited(_run(context, ref, _CardAction.archive)),
      },
      child: InkWell(
        customBorder: BhcShapes.of(context).border(BhcShapes.of(context).row),
        onTap: () => ref.read(episodeTapProvider)(podcast, episode),
        onLongPress: () => unawaited(_showMenu(context, ref)),
        onSecondaryTapUp: (details) =>
            unawaited(_showMenu(context, ref, at: details.globalPosition)),
        child: child,
      ),
    );
  }
}

TextStyle? _displayTitle(ThemeData theme, {required double size}) =>
    theme.textTheme.titleMedium?.copyWith(
      fontFamily:
          theme.extension<BhcTypography>()?.display ??
          BhcTypography.standard.display,
      fontSize: size,
      height: 1.2,
      letterSpacing: -0.2,
      fontWeight: BhcType.medium,
    );

TextStyle? _small(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: BhcColors.of(context).muted);

/// The most recent started episode: large cover, up to two title lines,
/// podcast, thin amber progress, time left and the play button, the only
/// amber control of the library.
class ContinueListeningHero extends ConsumerWidget {
  const ContinueListeningHero({
    super.key,
    required this.podcast,
    required this.episode,
    required this.position,
  });

  final Podcast podcast;
  final Episode episode;
  final Duration position;

  static const double cover = 128;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final fraction = _fraction(episode, position);
    return _EpisodeCardShell(
      podcast: podcast,
      episode: episode,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CoverImage(
            url: episode.imageUrl ?? podcast.imageUrl,
            size: cover,
            radius: BhcShapes.of(context).tile,
          ),
          const SizedBox(width: BhcSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  episode.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _displayTitle(theme, size: 18),
                ),
                const SizedBox(height: 2),
                Text(
                  podcast.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _small(context),
                ),
                const SizedBox(height: BhcSpacing.md),
                if (fraction != null) ...[
                  _ProgressBar(value: fraction),
                  const SizedBox(height: 6),
                ],
                Text(
                  _timeText(l10n, episode, position),
                  style: _small(context),
                ),
                const SizedBox(height: BhcSpacing.md),
                _HeroPlayButton(podcast: podcast, episode: episode),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The hero's primary button follows playback like the episode detail's:
/// Pause while its episode plays, Resume when it is loaded and paused (no
/// reload), Play otherwise (starts it through [episodeTapProvider]).
class _HeroPlayButton extends ConsumerWidget {
  const _HeroPlayButton({required this.podcast, required this.episode});

  final Podcast podcast;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // Booleans only, so position ticks do not rebuild the button.
    final (loaded, playing) = ref.watch(
      playbackStateProvider.select((v) {
        final state = v.value;
        final isLoaded = isLoadedEpisode(state, podcast, episode);
        return (isLoaded, isLoaded && state!.playing);
      }),
    );
    final player = ref.read(episodePlayerProvider);
    return FilledButton.icon(
      key: const ValueKey('continue-hero-play'),
      onPressed: () {
        if (playing) {
          unawaited(player.pause());
        } else if (loaded) {
          unawaited(player.resume());
        } else {
          ref.read(episodeTapProvider)(podcast, episode);
        }
      },
      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
      label: Text(
        playing
            ? l10n.playerPause
            : loaded
            ? l10n.episodeNotesResume
            : l10n.playerPlay,
      ),
    );
  }
}

/// A smaller started episode: cover with a thin progress bar under it, two
/// title lines and time left.
class ContinueListeningCard extends StatelessWidget {
  const ContinueListeningCard({
    super.key,
    required this.podcast,
    required this.episode,
    required this.position,
  });

  final Podcast podcast;
  final Episode episode;
  final Duration position;

  static const double cover = 120;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fraction = _fraction(episode, position);
    return SizedBox(
      width: cover,
      child: _EpisodeCardShell(
        podcast: podcast,
        episode: episode,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CoverImage(
              url: episode.imageUrl ?? podcast.imageUrl,
              size: cover,
              radius: BhcShapes.of(context).tile,
            ),
            const SizedBox(height: 6),
            if (fraction != null)
              _ProgressBar(value: fraction)
            else
              const SizedBox(height: 3),
            const SizedBox(height: 6),
            Text(
              episode.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _displayTitle(Theme.of(context), size: 14),
            ),
            const SizedBox(height: 2),
            Text(_timeText(l10n, episode, position), style: _small(context)),
          ],
        ),
      ),
    );
  }
}
