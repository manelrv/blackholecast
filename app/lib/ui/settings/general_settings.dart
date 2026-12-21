import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/appearance_mode.dart';
import '../../domain/episode_list.dart' show EpisodeSort;
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../widgets/episode_sort_label.dart';
import '../widgets/group_label.dart';
import '../theme/bhc_tokens.dart';
import 'theme_picker.dart';

/// Settings > General: appearance (mode and theme) and the default episode
/// order.
class GeneralSettings extends ConsumerWidget {
  const GeneralSettings({super.key});

  Future<void> _pickDefaultEpisodeSort(
    BuildContext context, {
    required EpisodeSort selected,
    required Future<void> Function(EpisodeSort) store,
  }) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<EpisodeSort>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.settingsDefaultEpisodeSort),
        children: [
          for (final sort in EpisodeSort.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(sort),
              child: Row(
                children: [
                  Expanded(child: Text(episodeSortLabel(l10n, sort))),
                  if (sort == selected) const Icon(Icons.check),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.settingsAppearance),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: SegmentedButton<AppearanceMode>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: AppearanceMode.system,
                label: Text(l10n.appearanceSystem),
              ),
              ButtonSegment(
                value: AppearanceMode.dark,
                label: Text(l10n.appearanceDark),
              ),
              ButtonSegment(
                value: AppearanceMode.light,
                label: Text(l10n.appearanceLight),
              ),
            ],
            selected: {
              ref.watch(appearanceProvider).value ?? AppearanceMode.system,
            },
            onSelectionChanged: (s) =>
                ref.read(appearanceRepositoryProvider).set(s.first),
          ),
        ),
        const ThemePicker(),
        ListTile(
          title: Text(l10n.settingsDefaultEpisodeSort),
          subtitle: Text(episodeSortLabel(l10n, settings.defaultEpisodeSort)),
          onTap: () => _pickDefaultEpisodeSort(
            context,
            selected: settings.defaultEpisodeSort,
            store: repository.setDefaultEpisodeSort,
          ),
        ),
      ],
    );
  }
}
