import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart';
import '../widgets/format_duration.dart';

/// The "Now playing" card at the top of the queue (S6): the library hero's
/// anatomy, smaller. Cover, title, podcast, a thin amber progress bar, the
/// time left and the play / pause control, the one amber control of the
/// screen.
class QueueNowPlaying extends ConsumerWidget {
  const QueueNowPlaying({super.key, required this.playback});

  /// A state with an episode loaded.
  final PlaybackState playback;

  static const double cover = 72;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final episode = playback.episode!;
    final podcast = playback.podcast;
    final duration = playback.duration ?? episode.duration;
    final known = duration != null && duration > Duration.zero;
    final fraction = known
        ? (playback.position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : null;
    final String? time;
    if (known) {
      time = l10n.episodeTimeLeft(
        episodeLength(l10n, duration - playback.position),
      );
    } else if (playback.position > Duration.zero) {
      time = l10n.episodeListened(formatDuration(playback.position));
    } else {
      time = null;
    }
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final playing = playback.playing;
    final player = ref.read(episodePlayerProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.lg,
        BhcSpacing.edge,
        BhcSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.playerNowPlaying,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.muted,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: BhcSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CoverImage(
                url: episode.imageUrl ?? podcast?.imageUrl,
                size: cover,
                radius: BhcRadius.row,
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayEpisodeTitle(podcast?.title ?? '', episode.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: BhcType.display,
                        fontSize: 16,
                        height: 1.2,
                        letterSpacing: -0.2,
                        fontWeight: BhcType.medium,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      podcast?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                    if (fraction != null) ...[
                      const SizedBox(height: BhcSpacing.sm),
                      EpisodeProgressBar(value: fraction),
                    ],
                    if (time != null) ...[
                      const SizedBox(height: 6),
                      Text(time, style: small),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: BhcSpacing.sm),
              IconButton.filled(
                key: const ValueKey('queue-now-playing-toggle'),
                tooltip: playing ? l10n.playerPause : l10n.playerPlay,
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                onPressed: () =>
                    unawaited(playing ? player.pause() : player.resume()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
