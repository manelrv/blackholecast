import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../queue/queue_screen.dart';
import '../widgets/cover_image.dart';
import 'player_screen.dart';

/// Compact player for the bottom of a screen; empty while nothing is loaded.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playbackStateProvider).value ?? PlaybackState.idle;
    final episode = state.episode;
    if (episode == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final player = ref.read(episodePlayerProvider);
    final duration = state.duration;
    final progress = duration == null || duration.inMilliseconds == 0
        ? 0.0
        : (state.position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          );
    final subtitle = state.error != null
        ? l10n.playerError
        : state.podcast?.title ?? '';
    return Material(
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              episode.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (state.speed != 1.0)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            l10n.playerSpeedValue(state.speed),
                            style: Theme.of(context).textTheme.labelLarge,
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
            LinearProgressIndicator(value: progress, minHeight: 2),
          ],
        ),
      ),
    );
  }
}

/// Play/pause button, or a progress indicator while the episode loads.
class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({
    super.key,
    required this.state,
    required this.player,
    this.size = 24,
  });

  final PlaybackState state;
  final EpisodePlayer player;
  final double size;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (state.loading) {
      return SizedBox(
        width: size + 24,
        height: size + 24,
        child: Center(
          child: SizedBox(
            width: size,
            height: size,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              semanticsLabel: l10n.playerLoading,
            ),
          ),
        ),
      );
    }
    return IconButton(
      iconSize: size,
      tooltip: state.playing ? l10n.playerPause : l10n.playerPlay,
      icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
      onPressed: state.playing ? player.pause : player.resume,
    );
  }
}
