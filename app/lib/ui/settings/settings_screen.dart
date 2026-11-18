import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/speed_sheet.dart';

/// App settings. For now: playback defaults (speed and skip intervals).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _pickSeconds(
    BuildContext context, {
    required String title,
    required List<int> options,
    required int selected,
    required Future<void> Function(int) store,
  }) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final seconds in options)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(seconds),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.durationSeconds(seconds))),
                  if (seconds == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await store(picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final repository = ref.read(playbackSettingsRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              l10n.settingsPlayback,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ),
          ListTile(
            title: Text(l10n.settingsDefaultSpeed),
            subtitle: Text(l10n.playerSpeedValue(settings.speed)),
            onTap: () => showSpeedSheet(context),
          ),
          ListTile(
            title: Text(l10n.settingsSkipBack),
            subtitle: Text(l10n.durationSeconds(settings.skipBack)),
            onTap: () => _pickSeconds(
              context,
              title: l10n.settingsSkipBack,
              options: skipBackOptions,
              selected: settings.skipBack,
              store: repository.setSkipBack,
            ),
          ),
          ListTile(
            title: Text(l10n.settingsSkipForward),
            subtitle: Text(l10n.durationSeconds(settings.skipForward)),
            onTap: () => _pickSeconds(
              context,
              title: l10n.settingsSkipForward,
              options: skipForwardOptions,
              selected: settings.skipForward,
              store: repository.setSkipForward,
            ),
          ),
        ],
      ),
    );
  }
}
