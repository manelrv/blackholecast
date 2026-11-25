import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/downloads/downloads_screen.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:blackholecast/ui/stats/stats_screen.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_history_repository.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  Future<void> pump(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) => pumpApp(
    tester,
    FakePodcastRepository(),
    overrides: [
      historyRepositoryProvider.overrideWithValue(FakeHistoryRepository()),
      listeningStatsRepositoryProvider.overrideWithValue(
        FakeListeningStatsRepository(),
      ),
      ...overrides,
    ],
  );

  testWidgets('lists the title and the five entries with their icons', (
    tester,
  ) async {
    await pump(tester);
    await openTab(tester, ShellTab.you);
    expect(find.text(l10n.navYou), findsWidgets);
    expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    for (final (title, icon) in [
      (l10n.historyTitle, Icons.history),
      (l10n.statsTitle, Icons.bar_chart),
      (l10n.downloadsTitle, Icons.download),
      (l10n.settingsAccount, Icons.person_outline),
      (l10n.settingsTitle, Icons.settings),
    ]) {
      final tile = find.widgetWithText(ListTile, title);
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.byIcon(icon)),
        findsOneWidget,
      );
    }
  });

  for (final (title, screen) in [
    (l10n.historyTitle, HistoryScreen),
    (l10n.statsTitle, StatsScreen),
    (l10n.downloadsTitle, DownloadsScreen),
    (l10n.settingsTitle, SettingsScreen),
  ]) {
    testWidgets('$title opens its screen and back returns to You', (
      tester,
    ) async {
      await pump(tester);
      await openYouEntry(tester, title);
      expect(find.byType(screen), findsOneWidget);
      // The title is an app bar title or, in the redesigned screens, the
      // screen's own header.
      expect(
        find.descendant(of: find.byType(screen), matching: find.text(title)),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    });
  }

  testWidgets('Account: no server in this build says so and opens Settings', (
    tester,
  ) async {
    await pump(tester);
    await openTab(tester, ShellTab.you);
    expect(find.text(l10n.accountUnavailable), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsAccount));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('Account: signed out offers sign-in', (tester) async {
    await pump(
      tester,
      overrides: [
        accountsAvailableProvider.overrideWithValue(true),
        accountRepositoryProvider.overrideWithValue(FakeAccountRepository()),
      ],
    );
    await openTab(tester, ShellTab.you);
    expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, l10n.settingsAccount));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.text(l10n.accountEmailLabel), findsWidgets);
  });

  testWidgets('Account: signed in shows the email', (tester) async {
    await pump(
      tester,
      overrides: [
        accountsAvailableProvider.overrideWithValue(true),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(const SignedIn(email: 'ana@example.com')),
        ),
      ],
    );
    await openTab(tester, ShellTab.you);
    expect(
      find.text(l10n.accountSignedInAs('ana@example.com')),
      findsOneWidget,
    );
  });
}
