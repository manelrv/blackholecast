import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/format_bytes.dart';
import '../widgets/group_label.dart';
import '../widgets/hairline_rule.dart';
import 'my_files_auto_delete_section.dart';
import 'settings_section.dart' show SettingsTarget;
import 'transcription_models_section.dart';
import 'watched_folder_row.dart';

/// Settings > Downloads and storage: the download switches, the transcription
/// models, My files automatic deletion, the watched folder and the image
/// cache. A [target] scrolls to one of its groups once it is built.
class DownloadsSettings extends ConsumerStatefulWidget {
  const DownloadsSettings({super.key, this.target});

  final SettingsTarget? target;

  @override
  ConsumerState<DownloadsSettings> createState() => _DownloadsSettingsState();
}

class _DownloadsSettingsState extends ConsumerState<DownloadsSettings> {
  final _downloadsKey = GlobalKey();
  final _storageKey = GlobalKey();
  final _myFilesKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final target = widget.target;
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final key = switch (target) {
        SettingsTarget.downloads => _downloadsKey,
        SettingsTarget.models => _storageKey,
        SettingsTarget.myFiles => _myFilesKey,
      };
      final context = key.currentContext;
      if (context == null || !mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0,
        duration: target == SettingsTarget.models
            ? BhcMotion.of(context).scroll
            : Duration.zero,
      );
    });
  }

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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final repository = ref.read(playbackSettingsRepositoryProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        const HairlineRule(indent: BhcSpacing.edge),
        GroupLabel(l10n.settingsStorage, key: _storageKey),
        if (ref.watch(platformServicesProvider).onDeviceTranscription)
          const TranscriptionModelsSection(),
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
      ],
    );
  }
}
