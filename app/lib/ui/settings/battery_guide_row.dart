import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_tokens.dart';

/// Settings > Playback (Android): some phone makers close apps in the
/// background to save battery, which stops playback with the screen off. The
/// row opens a short text on excluding the app from that, in general steps per
/// brand (the menus differ between versions). Text only: no package of the app
/// opens the system's app details. Not shown where the platform has no such
/// behaviour.
class BatteryGuideRow extends ConsumerWidget {
  const BatteryGuideRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(platformServicesProvider).batteryGuide) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return ListTile(
      key: const ValueKey('settings-battery-guide'),
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      leading: const Icon(Icons.battery_saver_outlined),
      title: Text(l10n.settingsBatteryGuide),
      subtitle: Text(l10n.settingsBatteryGuideHint),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.batteryGuideTitle),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final text in [
                  l10n.batteryGuideIntro,
                  l10n.batteryGuideXiaomi,
                  l10n.batteryGuideSamsung,
                  l10n.batteryGuideOnePlus,
                  l10n.batteryGuideOther,
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(text),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('battery-guide-close'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.batteryGuideClose),
            ),
          ],
        ),
      ),
    );
  }
}
