import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
const rowKey = ValueKey('settings-battery-guide');

/// S3 (I37, I1): Android only, a Settings > Playback row opens the short text
/// on excluding the app from the phone's battery saving.
void main() {
  Future<void> open(WidgetTester tester, TargetPlatform target) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      overrides: [
        platformServicesProvider.overrideWithValue(platformServicesFor(target)),
      ],
    );
    await openSettingsSection(
      tester,
      l10n.settingsTitle,
      SettingsSection.playback,
    );
    await tester.pumpAndSettle();
  }

  Future<void> scrollToEnd(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.text(l10n.settingsHeadsetButtons),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Android: the row is in Playback and opens the guidance', (
    tester,
  ) async {
    await open(tester, TargetPlatform.android);
    await scrollToEnd(tester);
    expect(find.byKey(rowKey), findsOneWidget);
    expect(find.text(l10n.settingsBatteryGuide), findsOneWidget);

    await tester.tap(find.byKey(rowKey));
    await tester.pumpAndSettle();
    expect(find.text(l10n.batteryGuideTitle), findsOneWidget);
    expect(find.text(l10n.batteryGuideIntro), findsOneWidget);
    expect(find.text(l10n.batteryGuideXiaomi), findsOneWidget);
    expect(find.text(l10n.batteryGuideSamsung), findsOneWidget);
    expect(find.text(l10n.batteryGuideOnePlus), findsOneWidget);
    expect(find.text(l10n.batteryGuideOther), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('battery-guide-close')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.batteryGuideTitle), findsNothing);
  });

  // macOS builds the native menu bar, which this harness cannot host; the
  // flag per platform is pinned in platform_services_test.dart.
  for (final target in [
    TargetPlatform.iOS,
    TargetPlatform.linux,
    TargetPlatform.windows,
  ]) {
    testWidgets('$target: no battery row', (tester) async {
      await open(tester, target);
      await scrollToEnd(tester);
      expect(find.byKey(rowKey), findsNothing);
      expect(find.text(l10n.settingsBatteryGuide), findsNothing);
    });
  }
}
