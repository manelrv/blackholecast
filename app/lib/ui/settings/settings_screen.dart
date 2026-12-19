import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/platform_services.dart';
import '../../domain/appearance_mode.dart';
import '../../domain/episode_list.dart' show EpisodeSort;
import '../../domain/playback_effects.dart';
import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../opml/opml_flows.dart';
import '../player/speed_sheet.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/episode_sort_label.dart';
import '../widgets/format_bytes.dart';
import '../widgets/group_label.dart';
import '../widgets/hairline_rule.dart';
import '../widgets/screen_header.dart';
import '../widgets/readable_width.dart';
import 'about_screen.dart';
import 'data_export_flow.dart';
import 'data_import_flow.dart';
import 'account_screen.dart';
import 'effects_choices.dart';
import 'generated_transcripts_section.dart';
import 'my_files_auto_delete_section.dart';
import 'watched_folder_row.dart';
import 'report_problem_tile.dart';
import 'theme_picker.dart';
import 'transcription_models_section.dart';
import 'transcription_settings_section.dart';

/// Opens [SettingsScreen] scrolled to the My files automatic deletion rows of
/// its Storage group.
Future<void> openSettingsAtMyFilesDeletion(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(showMyFilesDeletion: true),
      ),
    );

/// Opens [SettingsScreen] scrolled to its Downloads section (the mobile data
/// switch).
Future<void> openSettingsAtDownloads(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(showDownloads: true),
      ),
    );

/// App settings in labelled groups (S10): appearance, playback defaults (speed
/// and skip intervals, the queue's autoplay, what the headset buttons do), the
/// download options, the new-episode notification, the OPML import and export
/// of the subscriptions, a link to the account details and About.
class SettingsScreen extends ConsumerStatefulWidget {
  /// With [showDownloads] the screen opens scrolled to the Downloads section.
  const SettingsScreen({
    super.key,
    this.showDownloads = false,
    this.showMyFilesDeletion = false,
  });

  final bool showDownloads;

  /// Opens scrolled to the My files automatic deletion rows (Storage).
  final bool showMyFilesDeletion;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _downloadsKey = GlobalKey();
  final _storageKey = GlobalKey();
  final _myFilesKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.showDownloads || widget.showMyFilesDeletion) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = widget.showMyFilesDeletion
            ? _myFilesKey.currentContext
            : _downloadsKey.currentContext;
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

  /// Deletes the stored cover thumbnails (S7); they download again when a
  /// screen needs them. Says it worked only when it did; on a storage error
  /// it says so and the size line keeps showing what is still stored.
  Future<void> _clearImageCache() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    var cleared = true;
    try {
      await ref.read(coverCacheManagerProvider).clear();
    } catch (e) {
      cleared = false;
      debugPrint('Clearing the image cache failed (${e.runtimeType}).');
    }
    if (!mounted) return;
    ref.invalidate(imageCacheSizeProvider);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            cleared
                ? l10n.settingsImageCacheCleared
                : l10n.settingsImageCacheClearFailed,
          ),
        ),
      );
  }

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
    // Only the platforms with an engine that applies them show them (iOS and
    // Android): a setting that does nothing is not shown. Android's standard
    // engine also processes streamed episodes; iOS only downloaded ones so
    // far.
    final showEffects =
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
    final effectsOnStreams = defaultTargetPlatform == TargetPlatform.android;
    final effects =
        ref.watch(playbackEffectsProvider).value ??
        ref.read(playbackEffectsStoreProvider).current;
    const rule = HairlineRule(indent: BhcSpacing.edge);
    return Scaffold(
      // Every section is built (a lazy list could not scroll to one that is
      // off screen).
      body: SafeArea(
        bottom: false,
        // The header stays put (with its back arrow) while the groups scroll.
        child: Column(
          children: [
            ReadableWidth(
              child: ScreenHeader(
                title: l10n.settingsTitle,
                titleKey: const ValueKey('settings-title'),
              ),
            ),
            Expanded(
              child: ReadableInset(
                builder: (context, inset) => SingleChildScrollView(
                  padding: inset,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GroupLabel(l10n.settingsAppearance),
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
                            ref.watch(appearanceProvider).value ??
                                AppearanceMode.system,
                          },
                          onSelectionChanged: (s) => ref
                              .read(appearanceRepositoryProvider)
                              .set(s.first),
                        ),
                      ),
                      const ThemePicker(),
                      rule,
                      GroupLabel(l10n.settingsPlayback),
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
                        subtitle: Text(
                          l10n.durationSeconds(settings.skipForward),
                        ),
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
                          onTap: () =>
                              _pickTrimLevel(context, selected: effects.trim),
                        ),
                        SwitchListTile(
                          title: Text(l10n.settingsVoiceBoost),
                          subtitle: Text(l10n.settingsVoiceBoostHint),
                          value: effects.boost,
                          onChanged: (on) => _saveEffect(
                            () => ref
                                .read(playbackEffectsStoreProvider)
                                .setBoost(on),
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
                        subtitle: Text(
                          _headsetLabel(l10n, settings.headsetButtons),
                        ),
                        onTap: () => _pickHeadsetMode(
                          context,
                          selected: settings.headsetButtons,
                          store: repository.setHeadsetButtons,
                        ),
                      ),
                      ListTile(
                        title: Text(l10n.settingsDefaultEpisodeSort),
                        subtitle: Text(
                          episodeSortLabel(l10n, settings.defaultEpisodeSort),
                        ),
                        onTap: () => _pickDefaultEpisodeSort(
                          context,
                          selected: settings.defaultEpisodeSort,
                          store: repository.setDefaultEpisodeSort,
                        ),
                      ),
                      rule,
                      GroupLabel(l10n.settingsDownloads, key: _downloadsKey),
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
                      rule,
                      GroupLabel(l10n.settingsTranscription),
                      TranscriptionSettingsSection(
                        onChangeModel: () {
                          final target = _storageKey.currentContext;
                          if (target != null) {
                            Scrollable.ensureVisible(
                              target,
                              alignment: 0,
                              duration: BhcMotion.of(context).scroll,
                            );
                          }
                        },
                      ),
                      rule,
                      GroupLabel(l10n.settingsStorage, key: _storageKey),
                      if (ref
                          .watch(platformServicesProvider)
                          .onDeviceTranscription)
                        const TranscriptionModelsSection(),
                      // Kept transcripts are listed wherever there are some,
                      // even where this platform cannot generate more.
                      if (ref
                              .watch(platformServicesProvider)
                              .onDeviceTranscription ||
                          (ref
                                      .watch(generatedTranscriptsUsageProvider)
                                      .value
                                      ?.count ??
                                  0) >
                              0)
                        const GeneratedTranscriptsRow(),
                      MyFilesAutoDeleteSection(labelKey: _myFilesKey),
                      // Android only; hides itself elsewhere.
                      const WatchedFolderRow(),
                      GroupLabel(l10n.settingsStorageImages),
                      ListTile(
                        key: const ValueKey('settings-clear-image-cache'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: BhcSpacing.edge,
                        ),
                        leading: const Icon(Icons.delete_outline),
                        title: Text(l10n.settingsClearImageCache),
                        subtitle: Text(
                          l10n.settingsImageCacheSize(
                            formatBytes(
                              ref.watch(imageCacheSizeProvider).value ?? 0,
                              Localizations.localeOf(context).toString(),
                            ),
                          ),
                        ),
                        onTap: _clearImageCache,
                      ),
                      // Only the background refresh posts it: not shown where
                      // there is none (macOS).
                      if (currentPlatformServices.backgroundRefresh) ...[
                        rule,
                        GroupLabel(l10n.settingsNotifications),
                        SwitchListTile(
                          title: Text(l10n.settingsNotifyNewEpisodes),
                          subtitle: Text(l10n.settingsNotifyNewEpisodesHint),
                          value: settings.notifyNewEpisodes,
                          onChanged: _setNotify,
                        ),
                      ],
                      rule,
                      GroupLabel(l10n.settingsSubscriptions),
                      Builder(
                        builder: (entryContext) => ListTile(
                          key: const ValueKey('settings-opml-import'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: BhcSpacing.edge,
                          ),
                          leading: const Icon(Icons.file_download_outlined),
                          title: Text(l10n.opmlImportAction),
                          subtitle: Text(l10n.settingsImportOpmlHint),
                          onTap: () => startOpmlImport(entryContext, ref),
                        ),
                      ),
                      Builder(
                        builder: (entryContext) => ListTile(
                          key: const ValueKey('settings-opml-export'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: BhcSpacing.edge,
                          ),
                          leading: const Icon(Icons.file_upload_outlined),
                          title: Text(l10n.settingsExportOpml),
                          subtitle: Text(l10n.settingsExportOpmlHint),
                          onTap: () =>
                              exportOpmlSubscriptions(entryContext, ref),
                        ),
                      ),
                      Builder(
                        builder: (entryContext) => ListTile(
                          key: const ValueKey('settings-export-all'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: BhcSpacing.edge,
                          ),
                          leading: const Icon(Icons.folder_zip_outlined),
                          title: Text(l10n.settingsExportAllData),
                          subtitle: Text(l10n.settingsExportAllDataHint),
                          onTap: () => exportAllData(entryContext, ref),
                        ),
                      ),
                      ListTile(
                        key: const ValueKey('settings-import-all'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: BhcSpacing.edge,
                        ),
                        leading: const Icon(Icons.unarchive_outlined),
                        title: Text(l10n.settingsImportAllData),
                        subtitle: Text(l10n.settingsImportAllDataHint),
                        onTap: () => importAllData(context, ref),
                      ),
                      rule,
                      GroupLabel(l10n.settingsAccount),
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: BhcSpacing.edge,
                        ),
                        title: Text(l10n.settingsAccount),
                        trailing: Icon(
                          Icons.chevron_right,
                          color: BhcColors.of(context).muted,
                        ),
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => const AccountScreen(),
                          ),
                        ),
                      ),
                      rule,
                      GroupLabel(l10n.settingsAbout),
                      ReportProblemTile(),
                      const AboutRows(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
