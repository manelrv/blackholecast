import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_actions_menu.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart';
import '../widgets/format_duration.dart';
import 'person_widgets.dart';

/// "Highlight": the clips the creator marked in an episode
/// (`podcast:soundbite`), each a card that plays the episode from the clip's
/// start and stops when its length has played. Nothing without any.
class SoundbitesSection extends ConsumerWidget {
  const SoundbitesSection({
    super.key,
    required this.podcast,
    required this.episode,
    this.inset = 0,
  });

  final Podcast podcast;
  final Episode episode;

  /// Space at both sides (the episode detail already pads its content).
  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clips =
        ref
            .watch(episodeSoundbitesProvider((podcast.feedUrl, episode.guid)))
            .value ??
        const [];
    if (clips.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('episode-soundbites'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiscoverySectionHeader(
          AppLocalizations.of(context).discoveryClipTitle,
          inset: inset,
        ),
        for (final (i, clip) in clips.indexed)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, BhcSpacing.md),
            child: SoundbiteCard(
              key: ValueKey('soundbite-$i'),
              index: i,
              podcast: podcast,
              episode: episode,
              clip: clip,
            ),
          ),
      ],
    );
  }
}

/// One highlight clip as a card: its podcast cover, a muted line ([source],
/// else "Picked by the creator"), the title, progress and the play button.
/// With [onOpen] the card itself opens something (the episode); the play
/// button always plays the clip.
class SoundbiteCard extends ConsumerWidget {
  const SoundbiteCard({
    super.key,
    required this.index,
    required this.podcast,
    required this.episode,
    required this.clip,
    this.source,
    this.onOpen,
  });

  final int index;
  final Podcast podcast;
  final Episode episode;
  final Soundbite clip;
  final String? source;
  final VoidCallback? onOpen;

  /// Play, pause or resume, by what this clip is doing.
  void _toggle(WidgetRef ref, {required bool active, required bool playing}) {
    final clips = ref.read(clipControllerProvider);
    if (active) {
      unawaited(
        playing ? ref.read(episodePlayerProvider).pause() : clips.resume(),
      );
    } else {
      unawaited(
        clips
            .play(podcast, episode, clip)
            // The player shows its own errors; the card just stays idle.
            .catchError((Object _) {}),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final active =
        ref.watch(activeClipProvider).value?.isFor(podcast, episode, clip) ??
        false;
    final playing =
        active &&
        ref.watch(playbackStateProvider.select((v) => v.value?.playing)) ==
            true;
    final position = active
        ? ref.watch(playbackStateProvider.select((v) => v.value?.position))
        : null;
    final progress = position == null
        ? 0.0
        : ((position - clip.start).inMilliseconds /
                  clip.duration.inMilliseconds)
              .clamp(0.0, 1.0);
    final title = clip.title ?? episode.title;
    final card = Container(
      padding: const EdgeInsets.all(BhcSpacing.md),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CoverImage(
                url: episode.imageUrl ?? podcast.imageUrl,
                size: 40,
                radius: BhcShapes.of(context).row,
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Text(
                  source ?? l10n.discoveryClipByCreator,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: BhcSpacing.sm),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: BhcSpacing.sm),
          EpisodeProgressBar(value: progress),
          const SizedBox(height: BhcSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.discoveryClipMeta(
                    formatDuration(clip.duration),
                    formatDuration(clip.start),
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
              IconButton(
                key: ValueKey('soundbite-play-$index'),
                tooltip: playing
                    ? l10n.discoveryClipPause
                    : l10n.discoveryClipPlay,
                icon: Icon(
                  playing
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  size: 32,
                ),
                onPressed: () => _toggle(ref, active: active, playing: playing),
              ),
            ],
          ),
        ],
      ),
    );
    if (onOpen == null) return card;
    return EpisodeMenuRegion(
      podcast: podcast,
      episode: episode,
      child: InkWell(
        borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        onTap: onOpen,
        child: card,
      ),
    );
  }
}
