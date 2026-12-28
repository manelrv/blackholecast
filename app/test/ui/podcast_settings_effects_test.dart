import 'dart:async';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_settings_screen.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_platform_menu_delegate.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// Silence trimming and voice boost are done by the iOS and Android engines;
/// a platform without them (macOS, Linux) does not show their rows, as the
/// general Settings screen does not.
final l10n = lookupAppLocalizations(const Locale('en'));
final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

Future<void> open(WidgetTester tester, TargetPlatform platform) async {
  final binding = WidgetsBinding.instance;
  final old = binding.platformMenuDelegate;
  binding.platformMenuDelegate = FakePlatformMenuDelegate();
  addTearDown(() => binding.platformMenuDelegate = old);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 1600);
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: ShellTab.home,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
    ],
  );
  unawaited(
    Navigator.of(tester.element(find.byType(AppShell))).push<void>(
      MaterialPageRoute(builder: (_) => PodcastSettingsScreen(podcast: alpha)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
    testWidgets('$platform has no silence trimming, voice boost or their '
        'note, and keeps the rest of Playback', (tester) async {
      await open(tester, platform);
      expect(find.text(l10n.settingsTrimSilences), findsNothing);
      expect(find.text(l10n.settingsVoiceBoost), findsNothing);
      expect(find.text(l10n.podcastEffectsNote), findsNothing);
      expect(find.text(l10n.podcastSkipOutro), findsOneWidget);
      expect(find.text(l10n.skipSponsorChaptersTitle), findsOneWidget);
    });
  }

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    testWidgets('$platform keeps both rows and the note', (tester) async {
      await open(tester, platform);
      expect(find.text(l10n.settingsTrimSilences), findsOneWidget);
      expect(find.text(l10n.settingsVoiceBoost), findsOneWidget);
      expect(find.text(l10n.podcastEffectsNote), findsOneWidget);
    });
  }
}
