import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Opens the speed sheet: a slider (0.5×–3.0×, 0.1 steps) and the presets.
/// The chosen speed is stored as the default for every episode.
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

  void _store(double speed) =>
      ref.read(playbackSettingsRepositoryProvider).setSpeed(speed);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final stored =
        ref.watch(playbackSettingsProvider).value?.speed ?? defaultSpeed;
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
            const SizedBox(height: 8),
            Text(
              l10n.playerSpeedValue(shown),
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            Slider(
              semanticFormatterCallback: (v) => l10n.playerSpeedValue(v),
              min: minSpeed,
              max: maxSpeed,
              divisions: ((maxSpeed - minSpeed) * 10).round(),
              label: l10n.playerSpeedValue(shown),
              value: shown.clamp(minSpeed, maxSpeed),
              onChanged: (v) => setState(() => _dragging = normalizeSpeed(v)),
              onChangeEnd: (v) {
                setState(() => _dragging = null);
                _store(v);
              },
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final preset in speedPresets)
                  ChoiceChip(
                    label: Text(l10n.playerSpeedValue(preset)),
                    selected: (stored - preset).abs() < 1e-9,
                    onSelected: (_) => _store(preset),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
