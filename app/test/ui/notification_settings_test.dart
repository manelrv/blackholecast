import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_new_episode_notifier.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

Future<
  ({FakePlaybackSettingsRepository settings, FakeNewEpisodeNotifier notifier})
>
openSettings(
  WidgetTester tester, {
  bool permission = true,
  PlaybackSettings initial = const PlaybackSettings(),
  String locale = 'en',
  bool openSection = true,
}) async {
  final settings = FakePlaybackSettingsRepository(initial);
  final notifier = FakeNewEpisodeNotifier(permission: permission);
  await pumpApp(
    tester,
    FakePodcastRepository(),
    settings: settings,
    notifier: notifier,
    locale: locale,
  );
  final title = lookupAppLocalizations(Locale(locale)).settingsTitle;
  if (openSection) {
    await openSettingsSection(tester, title, SettingsSection.notifications);
  } else {
    await openYouEntry(tester, title);
  }
  return (settings: settings, notifier: notifier);
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  Finder tile(AppLocalizations l) =>
      find.widgetWithText(SwitchListTile, l.settingsNotifyNewEpisodes);

  Future<void> reveal(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(
      f,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }

  testWidgets('the switch is off by default, with its section and hint', (
    tester,
  ) async {
    await openSettings(tester);
    await reveal(tester, tile(l10n));
    expect(tester.widget<SwitchListTile>(tile(l10n)).value, isFalse);
    expect(find.text(l10n.settingsNotifications), findsOneWidget);
    expect(find.text(l10n.settingsNotifyNewEpisodesHint), findsOneWidget);
  });

  testWidgets('macOS has no background refresh: no section, no switch', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await openSettings(tester, openSection: false);
    expect(
      find.widgetWithText(ListTile, l10n.settingsSectionData),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(ListTile, l10n.settingsSectionNotifications),
      findsNothing,
    );
    expect(find.text(l10n.settingsNotifyNewEpisodes), findsNothing);
  });

  testWidgets('shows the stored value', (tester) async {
    await openSettings(
      tester,
      initial: const PlaybackSettings(notifyNewEpisodes: true),
    );
    await reveal(tester, tile(l10n));
    expect(tester.widget<SwitchListTile>(tile(l10n)).value, isTrue);
  });

  testWidgets('turning it on asks for permission and stores it when granted', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await reveal(tester, tile(l10n));
    await tester.tap(tile(l10n));
    await tester.pumpAndSettle();
    expect(h.notifier.permissionRequests, 1);
    expect(h.settings.notifyCalls, [true]);
    expect(tester.widget<SwitchListTile>(tile(l10n)).value, isTrue);
    expect(find.text(l10n.settingsNotifyNewEpisodesDenied), findsNothing);
  });

  testWidgets('a denied permission keeps it off and explains why', (
    tester,
  ) async {
    final h = await openSettings(tester, permission: false);
    await reveal(tester, tile(l10n));
    await tester.tap(tile(l10n));
    await tester.pumpAndSettle();
    expect(h.notifier.permissionRequests, 1);
    expect(h.settings.notifyCalls, isEmpty);
    expect(h.settings.current.notifyNewEpisodes, isFalse);
    expect(tester.widget<SwitchListTile>(tile(l10n)).value, isFalse);
    expect(find.text(l10n.settingsNotifyNewEpisodesDenied), findsOneWidget);
  });

  testWidgets('a permission request that throws counts as denied', (
    tester,
  ) async {
    final h = await openSettings(tester);
    h.notifier.permissionFailure = StateError('no plugin');
    await reveal(tester, tile(l10n));
    await tester.tap(tile(l10n));
    await tester.pumpAndSettle();
    expect(h.settings.notifyCalls, isEmpty);
    expect(find.text(l10n.settingsNotifyNewEpisodesDenied), findsOneWidget);
  });

  testWidgets('turning it off stores it without asking again', (tester) async {
    final h = await openSettings(
      tester,
      initial: const PlaybackSettings(notifyNewEpisodes: true),
    );
    await reveal(tester, tile(l10n));
    await tester.tap(tile(l10n));
    await tester.pumpAndSettle();
    expect(h.notifier.permissionRequests, 0);
    expect(h.settings.notifyCalls, [false]);
    expect(tester.widget<SwitchListTile>(tile(l10n)).value, isFalse);
  });

  for (final code in ['es', 'ca']) {
    testWidgets('is localized ($code)', (tester) async {
      await openSettings(tester, locale: code);
      final l = lookupAppLocalizations(Locale(code));
      await reveal(tester, tile(l));
      expect(find.text(l.settingsNotifications), findsOneWidget);
      expect(find.text(l.settingsNotifyNewEpisodesHint), findsOneWidget);
      expect(
        l.settingsNotifyNewEpisodes,
        isNot(l10n.settingsNotifyNewEpisodes),
      );
    });
  }
}
