import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_effects.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/speed_sheet.dart';
import '../theme/bhc_tokens.dart';
import 'battery_guide_row.dart';
import 'effects_choices.dart';

/// Settings > Playback: default speed, skip intervals, silence trimming and
/// voice boost (where an engine applies them), the queue's autoplay and the
/// headset buttons.
class PlaybackSettingsSection extends ConsumerStatefulWidget {
  const PlaybackSettingsSection({super.key});

  @override
  ConsumerState<PlaybackSettingsSection> createState() =>
      _PlaybackSettingsSectionState();
}

class _PlaybackSettingsSectionState
    extends ConsumerState<PlaybackSettingsSection> {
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

  Future<void> _pickHeadsetMode(
    BuildContext context, {
    required HeadsetButtonsMode selected,
    required Future<void> Function(HeadsetButtonsMode) store,
  }) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<HeadsetButtonsMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.settingsHeadsetButtons),
        children: [
          for (final mode in HeadsetButtonsMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(mode),
              child: Row(
                children: [
                  Expanded(child: Text(_headsetLabel(l10n, mode))),
                  if (mode == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await store(picked);
  }

  Future<void> _pickSleepFade(
    BuildContext context, {
    required int selected,
    required Future<void> Function(int) store,
  }) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.settingsSleepFade),
        children: [
          for (final seconds in sleepFadeOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(seconds),
              child: Row(
                children: [
                  Expanded(child: Text(_sleepFadeLabel(l10n, seconds))),
                  if (seconds == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await store(picked);
  }

  static String _sleepFadeLabel(AppLocalizations l10n, int seconds) =>
      seconds == 0 ? l10n.sleepFadeOff : l10n.durationSeconds(seconds);

  Future<void> _pickTrimLevel(
    BuildContext context, {
    required TrimLevel selected,
  }) async {
    final l10n = AppLocalizations.of(context);
    final store = ref.read(playbackEffectsStoreProvider);
    final picked = await showDialog<TrimLevel>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.settingsTrimSilences),
        children: [
          for (final level in TrimLevel.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(level),
              child: Row(
                children: [
                  Expanded(child: Text(trimLevelLabel(l10n, level))),
                  if (level == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await _saveEffect(() => store.setTrim(picked));
  }

  /// Runs a save of the effects; the store rolls back when it fails, and the
  /// message says so.
  Future<void> _saveEffect(Future<void> Function() save) async {
    try {
      await save();
    } catch (e) {
      debugPrint('Saving the playback effects failed (${e.runtimeType}).');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).settingsEffectsSaveFailed),
        ),
      );
    }
  }

  static String _headsetLabel(AppLocalizations l10n, HeadsetButtonsMode mode) =>
      switch (mode) {
        HeadsetButtonsMode.skip => l10n.headsetButtonsSkip,
        HeadsetButtonsMode.episode => l10n.headsetButtonsEpisode,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final repository = ref.read(playbackSettingsRepositoryProvider);
    // Only the platforms with an engine that applies them show them (iOS,
    // macOS and Android): a setting that does nothing is not shown. Android's
    // standard engine also processes streamed episodes; the native engine of
    // iOS and macOS only downloaded ones so far.
    final showEffects = ref.watch(
      platformServicesProvider.select((s) => s.hasAudioEffects),
    );
    final effectsOnStreams = defaultTargetPlatform == TargetPlatform.android;
    final effects =
        ref.watch(playbackEffectsProvider).value ??
        ref.read(playbackEffectsStoreProvider).current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        if (showEffects) ...[
          ListTile(
            title: Text(l10n.settingsTrimSilences),
            subtitle: Text(trimLevelLabel(l10n, effects.trim)),
            onTap: () => _pickTrimLevel(context, selected: effects.trim),
          ),
          SwitchListTile(
            title: Text(l10n.settingsVoiceBoost),
            subtitle: Text(l10n.settingsVoiceBoostHint),
            value: effects.boost,
            onChanged: (on) => _saveEffect(
              () => ref.read(playbackEffectsStoreProvider).setBoost(on),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              BhcSpacing.edge,
              0,
              BhcSpacing.edge,
              8,
            ),
            child: Text(
              effectsOnStreams
                  ? l10n.settingsEffectsNoteAll
                  : l10n.settingsEffectsNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
        SwitchListTile(
          title: Text(l10n.settingsAutoplayQueue),
          subtitle: Text(l10n.settingsAutoplayQueueHint),
          value: settings.autoplayQueue,
          onChanged: repository.setAutoplayQueue,
        ),
        SwitchListTile(
          title: Text(l10n.settingsContinueWithPodcast),
          subtitle: Text(l10n.settingsContinueWithPodcastHint),
          value: settings.continueWithPodcast,
          onChanged: repository.setContinueWithPodcast,
        ),
        ListTile(
          title: Text(l10n.settingsHeadsetButtons),
          subtitle: Text(_headsetLabel(l10n, settings.headsetButtons)),
          onTap: () => _pickHeadsetMode(
            context,
            selected: settings.headsetButtons,
            store: repository.setHeadsetButtons,
          ),
        ),
        ListTile(
          title: Text(l10n.settingsSleepFade),
          subtitle: Text(_sleepFadeLabel(l10n, settings.sleepFadeSeconds)),
          onTap: () => _pickSleepFade(
            context,
            selected: settings.sleepFadeSeconds,
            store: repository.setSleepFadeSeconds,
          ),
        ),
        // Android only; hides itself elsewhere.
        const BatteryGuideRow(),
      ],
    );
  }
}
