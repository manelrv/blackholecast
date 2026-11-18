import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;
import '../widgets/cover_image.dart';
import 'mini_player.dart' show PlayPauseButton;

const _back = Duration(seconds: -15);
const _forward = Duration(seconds: 30);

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
    final episode = state.episode;
    final duration = state.duration;
    final totalMs = duration?.inMilliseconds.toDouble() ?? 0;
    final shownMs = (_dragging ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, totalMs);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.playerNowPlaying)),
      body: episode == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: CoverImage(
                        url: episode.imageUrl ?? state.podcast?.imageUrl,
                        size: 240,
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
                      IconButton(
                        iconSize: 36,
                        tooltip: l10n.playerBack15,
                        icon: const Icon(Icons.replay),
                        onPressed: () => player.seek(
                          skipBy(state.position, _back, duration),
                        ),
                      ),
                      PlayPauseButton(state: state, player: player, size: 48),
                      IconButton(
                        iconSize: 36,
                        tooltip: l10n.playerForward30,
                        icon: const Icon(Icons.forward_30),
                        onPressed: () => player.seek(
                          skipBy(state.position, _forward, duration),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
