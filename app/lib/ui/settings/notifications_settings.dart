import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/playback_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Settings > Notifications: the new-episode notification. The section is only
/// listed where a background refresh posts it (not macOS).
class NotificationsSettings extends ConsumerStatefulWidget {
  const NotificationsSettings({super.key});

  @override
  ConsumerState<NotificationsSettings> createState() =>
      _NotificationsSettingsState();
}

class _NotificationsSettingsState extends ConsumerState<NotificationsSettings> {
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
    return SwitchListTile(
      title: Text(l10n.settingsNotifyNewEpisodes),
      subtitle: Text(l10n.settingsNotifyNewEpisodesHint),
      value: settings.notifyNewEpisodes,
      onChanged: _setNotify,
    );
  }
}
