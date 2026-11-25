import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/appearance_mode.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../opml/opml_flows.dart';
import '../player/speed_sheet.dart';
import 'account_section.dart';

/// Opens [SettingsScreen] scrolled to its Downloads section (the mobile data
/// switch).
Future<void> openSettingsAtDownloads(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(showDownloads: true),
      ),
    );

/// App settings: the optional account, playback defaults (speed and skip intervals), the queue's
/// autoplay, what the headset buttons do, the download options, the
/// new-episode notification and the OPML import and export.
class SettingsScreen extends ConsumerStatefulWidget {
  /// With [showDownloads] the screen opens scrolled to the Downloads section.
  const SettingsScreen({super.key, this.showDownloads = false});

  final bool showDownloads;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _downloadsKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.showDownloads) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _downloadsKey.currentContext;
        if (target != null && mounted) {
          Scrollable.ensureVisible(target, alignment: 0);
        }
      });
    }
  }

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

  static String _headsetLabel(AppLocalizations l10n, HeadsetButtonsMode mode) =>
      switch (mode) {
        HeadsetButtonsMode.skip => l10n.headsetButtonsSkip,
        HeadsetButtonsMode.episode => l10n.headsetButtonsEpisode,
      };

  /// Turning the switch on needs the system permission; without it the switch
  /// stays off and the message says where to allow notifications.
  Future<void> _setNotify(bool value) async {
    final repository = ref.read(playbackSettingsRepositoryProvider);
    if (!value) {
      await repository.setNotifyNewEpisodes(false);
      return;
    }
    final notifier = ref.read(newEpisodeNotifierProvider);
    var granted = false;
    try {
      granted = await notifier.requestPermission();
    } catch (e) {
      debugPrint('Notification permission request failed (${e.runtimeType}).');
    }
    if (granted) {
      await repository.setNotifyNewEpisodes(true);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).settingsNotifyNewEpisodesDenied,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final repository = ref.read(playbackSettingsRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      // Every section is built (a lazy list could not scroll to one that is
      // off screen).
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AccountSection(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Text(
                l10n.settingsAppearance,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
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
            Padding(
              key: _downloadsKey,
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Text(
                l10n.settingsDownloads,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            ),
            SwitchListTile(
              title: Text(l10n.settingsAllowMobileData),
              subtitle: Text(l10n.settingsAllowMobileDataHint),
              value: settings.allowMobileData,
              onChanged: repository.setAllowMobileData,
            ),
            SwitchListTile(
              title: Text(l10n.settingsDeleteAfterListening),
              subtitle: Text(l10n.settingsDeleteAfterListeningHint),
              value: settings.deleteAfterListening,
              onChanged: repository.setDeleteAfterListening,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Text(
                l10n.settingsNotifications,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            ),
            SwitchListTile(
              title: Text(l10n.settingsNotifyNewEpisodes),
              subtitle: Text(l10n.settingsNotifyNewEpisodesHint),
              value: settings.notifyNewEpisodes,
              onChanged: _setNotify,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Text(
                l10n.settingsSubscriptions,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            ),
            ListTile(
              title: Text(l10n.settingsImportOpml),
              subtitle: Text(l10n.settingsImportOpmlHint),
              onTap: () => startOpmlImport(context, ref),
            ),
            Builder(
              builder: (tileContext) => ListTile(
                title: Text(l10n.settingsExportOpml),
                subtitle: Text(l10n.settingsExportOpmlHint),
                onTap: () => exportOpmlSubscriptions(tileContext, ref),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
