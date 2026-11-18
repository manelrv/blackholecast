import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<FakePlaybackSettingsRepository> openSettings(
  WidgetTester tester, {
  PlaybackSettings initial = const PlaybackSettings(),
  String locale = 'en',
}) async {
  final settings = FakePlaybackSettingsRepository(initial);
  await pumpApp(
    tester,
    FakePodcastRepository(),
    settings: settings,
    locale: locale,
  );
  await tester.tap(
    find.byTooltip(lookupAppLocalizations(Locale(locale)).settingsTitle),
  );
  await tester.pumpAndSettle();
  return settings;
}

void main() {
  testWidgets('the library app bar has a gear that opens the settings', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    expect(find.byIcon(Icons.settings), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.settingsTitle));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, l10n.settingsTitle), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(l10n.homeEmptyLibrary), findsOneWidget);
  });

  testWidgets('shows the Playback section with the defaults', (tester) async {
    await openSettings(tester);
    expect(find.text(l10n.settingsPlayback), findsOneWidget);
    expect(
      find.widgetWithText(ListTile, l10n.settingsDefaultSpeed),
      findsOneWidget,
    );
    expect(find.text('1.0×'), findsOneWidget);
    expect(find.text('15 seconds'), findsOneWidget);
    expect(find.text('30 seconds'), findsOneWidget);
  });

  testWidgets('shows the stored values', (tester) async {
    await openSettings(
      tester,
      initial: const PlaybackSettings(speed: 1.5, skipBack: 5, skipForward: 90),
    );
    expect(find.text('1.5×'), findsOneWidget);
    expect(find.text('5 seconds'), findsOneWidget);
    expect(find.text('90 seconds'), findsOneWidget);
  });

  testWidgets('skip back offers 5/10/15/30/45/60 and stores the choice', (
    tester,
  ) async {
    final settings = await openSettings(tester);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsSkipBack));
    await tester.pumpAndSettle();
    for (final s in skipBackOptions) {
      expect(find.text(l10n.durationSeconds(s)), findsWidgets);
    }
    expect(find.text('90 seconds'), findsNothing);

    await tester.tap(find.text('45 seconds'));
    await tester.pumpAndSettle();
    expect(settings.skipBackCalls, [45]);
    expect(settings.current.skipBack, 45);
    expect(find.text('45 seconds'), findsOneWidget);
  });

  testWidgets('skip forward offers 10/15/30/45/60/90 and stores the choice', (
    tester,
  ) async {
    final settings = await openSettings(tester);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsSkipForward));
    await tester.pumpAndSettle();
    for (final s in skipForwardOptions) {
      expect(find.text(l10n.durationSeconds(s)), findsWidgets);
    }
    expect(find.text('5 seconds'), findsNothing);

    await tester.tap(find.text('90 seconds'));
    await tester.pumpAndSettle();
    expect(settings.skipForwardCalls, [90]);
    expect(find.text('90 seconds'), findsOneWidget);
  });

  testWidgets('default speed opens the speed sheet and stores the choice', (
    tester,
  ) async {
    final settings = await openSettings(tester);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsDefaultSpeed));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '2.0×'));
    await tester.pumpAndSettle();
    expect(settings.speedCalls, [2.0]);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('2.0×'), findsOneWidget);
  });

  testWidgets('is localized (es)', (tester) async {
    await openSettings(tester, locale: 'es');
    final es = lookupAppLocalizations(const Locale('es'));
    expect(find.text(es.settingsPlayback), findsOneWidget);
    expect(find.text(es.settingsSkipBack), findsOneWidget);
    expect(find.text('15 segundos'), findsOneWidget);
    expect(find.text('1,0×'), findsOneWidget);
  });
}
