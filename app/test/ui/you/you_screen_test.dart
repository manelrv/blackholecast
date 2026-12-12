import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/about_screen.dart';
import 'package:blackholecast/ui/settings/account_screen.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:blackholecast/ui/stats/stats_screen.dart';
import 'package:blackholecast/ui/you/you_screen.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_history_repository.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_sync_controller.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  Future<void> pump(
    WidgetTester tester, {
    List<Override> overrides = const [],
    FakeListeningStatsRepository? stats,
  }) => pumpApp(
    tester,
    FakePodcastRepository(),
    history: FakeHistoryRepository(),
    stats: stats ?? FakeListeningStatsRepository(),
    overrides: [...overrides],
  );

  /// A text inside the You screen (the tab bar also says "Library").
  Finder inYou(String text) =>
      find.descendant(of: find.byType(YouScreen), matching: find.text(text));

  testWidgets('lists the title, the App group and its two entries', (
    tester,
  ) async {
    await pump(tester);
    await openTab(tester, ShellTab.you);
    expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    expect(inYou(l10n.youGroupApp), findsOneWidget);
    for (final (title, icon) in [
      (l10n.settingsTitle, Icons.settings),
      (l10n.settingsAbout, Icons.info_outline),
    ]) {
      final tile = find.widgetWithText(ListTile, title);
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.byIcon(icon)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byType(YouScreen),
        matching: find.byType(ListTile),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('History, Bookmarks, Statistics, Downloads and OPML are not on '
      'You (they live on Home and in Settings)', (tester) async {
    await pump(tester);
    await openTab(tester, ShellTab.you);
    for (final title in [
      l10n.historyTitle,
      l10n.bookmarksTitle,
      l10n.statsTitle,
      l10n.downloadsTitle,
      l10n.opmlImportAction,
      l10n.settingsExportOpml,
    ]) {
      expect(inYou(title), findsNothing);
    }
  });

  testWidgets('the App group sits under the account card', (tester) async {
    await pump(tester);
    await openTab(tester, ShellTab.you);
    double y(Finder f) => tester.getTopLeft(f).dy;
    expect(
      y(find.byKey(const ValueKey('you-account-card'))),
      lessThan(y(inYou(l10n.youGroupApp))),
    );
    expect(y(inYou(l10n.youGroupApp)), lessThan(y(inYou(l10n.settingsTitle))));
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('$locale: entries are translated', (tester) async {
      final t = lookupAppLocalizations(Locale(locale));
      await pumpApp(tester, FakePodcastRepository(), locale: locale);
      await openTab(tester, ShellTab.you);
      for (final text in [t.youGroupApp, t.settingsAbout]) {
        expect(inYou(text), findsOneWidget);
      }
      expect(t.settingsAbout, isNot(l10n.settingsAbout));
    });
  }

  group('This week strip', () {
    Future<void> withWeek(WidgetTester tester, Duration listened) => pump(
      tester,
      stats: FakeListeningStatsRepository()
        ..statsFor = (_, _) =>
            ListeningStats(total: StatsTotals(listened: listened)),
    );

    testWidgets('shows the time listened and opens Statistics', (tester) async {
      await withWeek(tester, const Duration(hours: 5, minutes: 12));
      await openTab(tester, ShellTab.you);
      expect(find.text(l10n.historyThisWeek('5 h 12 min')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('you-week-strip')));
      await tester.pumpAndSettle();
      expect(find.byType(StatsScreen), findsOneWidget);
    });

    testWidgets('is hidden when the week has no time', (tester) async {
      await withWeek(tester, Duration.zero);
      await openTab(tester, ShellTab.you);
      expect(find.byKey(const ValueKey('you-week-strip')), findsNothing);
    });
  });

  testWidgets('About opens the About screen', (tester) async {
    await pump(tester);
    await openYouEntry(tester, l10n.settingsAbout);
    expect(find.byType(AboutScreen), findsOneWidget);
    expect(find.text(l10n.aboutVersion(appVersion, appBuild)), findsOneWidget);
  });

  for (final (title, screen) in [(l10n.settingsTitle, SettingsScreen)]) {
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

  group('account card', () {
    const signedIn = SignedIn(email: 'ana@example.com');

    Future<void> pumpAccount(
      WidgetTester tester,
      AccountState state, {
      FakeSyncController? sync,
    }) => pumpApp(
      tester,
      FakePodcastRepository(),
      sync: sync,
      history: FakeHistoryRepository(),
      stats: FakeListeningStatsRepository(),
      overrides: [
        accountsAvailableProvider.overrideWithValue(true),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(state),
        ),
        accountClockProvider.overrideWithValue(
          () => DateTime.utc(2026, 11, 20, 12),
        ),
      ],
    );

    testWidgets('unavailable: a muted line, no sign-in', (tester) async {
      await pump(tester);
      await openTab(tester, ShellTab.you);
      expect(find.byKey(const ValueKey('you-account-card')), findsOneWidget);
      expect(find.text(l10n.accountUnavailable), findsOneWidget);
      expect(find.text(l10n.accountSignIn), findsNothing);
    });

    testWidgets('signed out: the optional-sync line and a Sign in button', (
      tester,
    ) async {
      await pumpAccount(tester, const SignedOut());
      await openTab(tester, ShellTab.you);
      expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
      expect(find.text(l10n.accountSyncNow), findsNothing);
      await tester.tap(find.widgetWithText(OutlinedButton, l10n.accountSignIn));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.text(l10n.accountEmailLabel), findsWidgets);
    });

    testWidgets('signed in: email, status line and Sync now', (tester) async {
      final sync = FakeSyncController(
        SyncStatus(lastSyncedAt: DateTime.utc(2026, 11, 20, 11, 58)),
      );
      await pumpAccount(tester, signedIn, sync: sync);
      await openTab(tester, ShellTab.you);
      expect(
        find.text(l10n.accountSignedInAs('ana@example.com')),
        findsOneWidget,
      );
      expect(find.text(l10n.accountSyncedMinutesAgo(2)), findsOneWidget);
      await tester.tap(find.text(l10n.accountSyncNow));
      await tester.pump();
      expect(sync.syncNows, 1);
    });

    testWidgets('signed in: Syncing… and an error line follow the sync', (
      tester,
    ) async {
      final sync = FakeSyncController(const SyncStatus(syncing: true));
      await pumpAccount(tester, signedIn, sync: sync);
      await openTab(tester, ShellTab.you);
      expect(find.text(l10n.accountSyncing), findsOneWidget);
      await tester.tap(find.text(l10n.accountSyncNow));
      await tester.pump();
      expect(sync.syncNows, 0);
      sync.emit(const SyncStatus(failure: SyncFailureKind.network));
      await tester.pumpAndSettle();
      expect(find.text(l10n.accountSyncFailed), findsOneWidget);
    });

    testWidgets('signed in: the card opens the account details', (
      tester,
    ) async {
      await pumpAccount(tester, signedIn);
      await openTab(tester, ShellTab.you);
      await tester.tap(find.byKey(const ValueKey('you-account-card')));
      await tester.pumpAndSettle();
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(find.text(l10n.accountSignOut), findsOneWidget);
      expect(find.text(l10n.accountDelete), findsOneWidget);
    });

    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('$locale: signed in fits a 320-point-wide screen', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pumpApp(
          tester,
          FakePodcastRepository(),
          locale: locale,
          sync: FakeSyncController(
            SyncStatus(lastSyncedAt: DateTime.utc(2026, 11, 20, 11)),
          ),
          overrides: [
            accountsAvailableProvider.overrideWithValue(true),
            accountRepositoryProvider.overrideWithValue(
              FakeAccountRepository(
                const SignedIn(
                  email: 'a-fairly-long-address@subdomain.example.com',
                ),
              ),
            ),
          ],
        );
        await openTab(tester, ShellTab.you);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
