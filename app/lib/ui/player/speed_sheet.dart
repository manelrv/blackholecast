import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Opens the speed sheet: a slider (0.5×–3.0×, 0.1 steps) and the presets.
/// The chosen speed is stored as the default for every episode, unless the
/// playing podcast has a speed of its own (S10): then it is that podcast's
/// speed that changes, and "Use default speed" removes it.
Future<void> showSpeedSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (_) => const SpeedSheet(),
);

class SpeedSheet extends ConsumerStatefulWidget {
  const SpeedSheet({super.key});

  @override
  ConsumerState<SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends ConsumerState<SpeedSheet> {
  /// Slider value while the user drags; null otherwise.
  double? _dragging;

  /// Stores [speed] for the playing podcast when it has its own speed, else as
  /// the default.
  /// The scope a slider drag started with: the podcast it edits, or null for
  /// the default speed. Kept until the drag ends, whatever happens to the
  /// settings meanwhile.
  ({Uri? feed})? _dragScope;

  void _store(double speed, Uri? podcastFeed) {
    if (podcastFeed != null) {
      ref
          .read(podcastPlaybackSettingsRepositoryProvider)
          .setSpeed(podcastFeed, speed);
    } else {
      ref.read(playbackSettingsRepositoryProvider).setSpeed(speed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final feed = ref.watch(playbackStateProvider).value?.podcast?.feedUrl;
    final podcastAsync = feed == null
        ? null
        : ref.watch(podcastPlaybackSettingsProvider(feed));
    // Until the playing podcast's setting is known, it is not known which
    // speed the sheet edits: the write controls wait.
    final loading = podcastAsync != null && !podcastAsync.hasValue;
    final podcastSpeed = podcastAsync?.value?.speed;
    // The podcast being edited: only when it has a speed of its own.
    final podcastFeed = podcastSpeed == null ? null : feed;
    final stored =
        podcastSpeed ??
        ref.watch(playbackSettingsProvider).value?.speed ??
        defaultSpeed;
    final shown = _dragging ?? stored;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.playerSpeed,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (podcastFeed != null)
              Text(
                l10n.playerSpeedPodcast,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            Text(
              l10n.playerSpeedValue(shown),
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            Slider(
              // Keeps its state (an edit in progress) when the label above it
              // appears or goes.
              key: const ValueKey('speed-slider'),
              semanticFormatterCallback: (v) => l10n.playerSpeedValue(v),
              min: minSpeed,
              max: maxSpeed,
              divisions: ((maxSpeed - minSpeed) * 10).round(),
              label: l10n.playerSpeedValue(shown),
              value: shown.clamp(minSpeed, maxSpeed),
              onChangeStart: loading
                  ? null
                  : (_) => _dragScope = (feed: podcastFeed),
              // New gestures wait for the scope to load; one in progress keeps
              // its end handler for the scope it started with.
              onChanged: loading && _dragScope == null
                  ? null
                  : (v) => setState(() => _dragging = normalizeSpeed(v)),
              onChangeEnd: loading && _dragScope == null
                  ? null
                  : (v) {
                      final scope = _dragScope ?? (feed: podcastFeed);
                      _dragScope = null;
                      setState(() => _dragging = null);
                      _store(v, scope.feed);
                    },
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final preset in speedPresets)
                  ChoiceChip(
                    label: Text(l10n.playerSpeedValue(preset)),
                    selected: (stored - preset).abs() < 1e-9,
                    onSelected: loading
                        ? null
                        : (_) => _store(preset, podcastFeed),
                  ),
              ],
            ),
            if (podcastFeed != null)
              TextButton(
                onPressed: () => ref
                    .read(podcastPlaybackSettingsRepositoryProvider)
                    .setSpeed(podcastFeed, null),
                child: Text(l10n.playerSpeedUseDefault),
              ),
          ],
        ),
      ),
    );
  }
}
