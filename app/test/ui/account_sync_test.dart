import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/block_status.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_account_repository.dart';
import '../support/fake_external_link_opener.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_sync_controller.dart';
import '../support/pump_app.dart';

/// The Account section once sync exists (S18): status, Sync now, the honest
/// sign-in copy, an unreadable keychain, and Back during a sign-in (T5).
void main() {
  final now = DateTime.utc(2026, 11, 20, 12);
  late FakeSyncController sync;

  AppLocalizations l10nOf(String locale) =>
      lookupAppLocalizations(Locale(locale));

  Future<void> openSettings(
    WidgetTester tester,
    FakeAccountRepository account, {
    String locale = 'en',
    DateTime Function()? clock,
    FakeExternalLinkOpener? opener,
  }) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      locale: locale,
      sync: sync,
      overrides: [
        accountRepositoryProvider.overrideWithValue(account),
        accountClockProvider.overrideWithValue(clock ?? () => now),
        accountsAvailableProvider.overrideWithValue(true),
        if (opener != null)
          externalLinkOpenerProvider.overrideWithValue(opener),
      ],
    );
    await openSettingsSection(
      tester,
      l10nOf(locale).settingsTitle,
      SettingsSection.accountAbout,
    );
    // The account details open from the Account row of Settings (S10).
    final row = find.widgetWithText(ListTile, l10nOf(locale).settingsAccount);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  const signedIn = SignedIn(email: 'ana@example.com');

  setUp(() => sync = FakeSyncController());

  group('status', () {
    testWidgets('signed in and never synced', (tester) async {
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(find.text(t.accountSignedInAs('ana@example.com')), findsOneWidget);
      expect(find.text(t.accountSyncNever), findsOneWidget);
      expect(find.text(t.accountSyncNow), findsOneWidget);
    });

    testWidgets('syncing, and Sync now waits', (tester) async {
      sync = FakeSyncController(const SyncStatus(syncing: true));
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(find.text(t.accountSyncing), findsOneWidget);
      await tester.tap(find.text(t.accountSyncNow));
      await tester.pump();
      expect(sync.syncNows, 0);
    });

    testWidgets('the status follows the controller', (tester) async {
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      sync.emit(const SyncStatus(syncing: true));
      await tester.pumpAndSettle();
      expect(find.text(t.accountSyncing), findsOneWidget);
      sync.emit(SyncStatus(lastSyncedAt: now));
      await tester.pumpAndSettle();
      expect(find.text(t.accountSyncedJustNow), findsOneWidget);
      sync.emit(
        SyncStatus(lastSyncedAt: now, failure: SyncFailureKind.network),
      );
      await tester.pumpAndSettle();
      expect(find.text(t.accountSyncFailed), findsOneWidget);
      expect(find.text(t.accountSyncedJustNow), findsNothing);
    });

    testWidgets('a failure that is not retried does not promise a retry', (
      tester,
    ) async {
      sync = FakeSyncController(
        const SyncStatus(failure: SyncFailureKind.unauthorized),
      );
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(find.text(t.accountSyncFailedNoRetry), findsOneWidget);
      expect(find.text(t.accountSyncFailed), findsNothing);
    });

    group('the failure reason (S3 of sync-failure-diagnostics)', () {
      final attempt = DateTime(2026, 11, 20, 14, 32);

      testWidgets('shows the reason and the time of the last attempt, until a '
          'success', (tester) async {
        sync = FakeSyncController(
          SyncStatus(
            failure: SyncFailureKind.server,
            failureStatusCode: 500,
            failedAt: attempt,
          ),
        );
        await openSettings(
          tester,
          FakeAccountRepository(signedIn),
          clock: () => attempt,
        );
        final t = l10nOf('en');
        expect(find.text('Server error (500)'), findsOneWidget);
        expect(
          find.text(
            t.accountSyncLastAttempt(DateFormat.jm('en').format(attempt)),
          ),
          findsOneWidget,
        );
        expect(find.text(t.accountSyncFailed), findsOneWidget);

        sync.emit(SyncStatus(lastSyncedAt: attempt));
        await tester.pumpAndSettle();
        expect(find.text('Server error (500)'), findsNothing);
        expect(find.textContaining('Last attempt'), findsNothing);
      });

      testWidgets('a network failure without a block says it could not reach '
          'the server', (tester) async {
        sync = FakeSyncController(
          SyncStatus(failure: SyncFailureKind.network, failedAt: attempt),
        );
        await openSettings(tester, FakeAccountRepository(signedIn));
        expect(find.text('Could not reach the server'), findsOneWidget);
      });

      testWidgets('a failure from another day shows the date too', (
        tester,
      ) async {
        final old = DateTime(2026, 11, 18, 9, 5);
        sync = FakeSyncController(
          SyncStatus(failure: SyncFailureKind.network, failedAt: old),
        );
        await openSettings(
          tester,
          FakeAccountRepository(signedIn),
          clock: () => attempt,
        );
        final t = l10nOf('en');
        expect(
          find.text(
            t.accountSyncLastAttempt(
              '${DateFormat.MMMd('en').format(old)}, ${DateFormat.jm('en').format(old)}',
            ),
          ),
          findsOneWidget,
        );
      });

      testWidgets('the LaLiga block notice keeps priority', (tester) async {
        sync = FakeSyncController(
          SyncStatus(
            failure: SyncFailureKind.network,
            failedAt: attempt,
            block: const BlockNotice(['Movistar']),
          ),
        );
        await openSettings(tester, FakeAccountRepository(signedIn));
        final t = l10nOf('en');
        expect(find.text(t.accountSyncBlocked('Movistar')), findsOneWidget);
        expect(find.text('Could not reach the server'), findsNothing);
        expect(find.textContaining('Last attempt'), findsNothing);
      });

      testWidgets('es', (tester) async {
        sync = FakeSyncController(
          SyncStatus(failure: SyncFailureKind.unauthorized, failedAt: attempt),
        );
        await openSettings(
          tester,
          FakeAccountRepository(signedIn),
          locale: 'es',
        );
        expect(find.textContaining('Último intento'), findsOneWidget);
      });
    });

    testWidgets('a rate limit shows the wait, then the plain failure', (
      tester,
    ) async {
      sync = FakeSyncController(
        SyncStatus(
          failure: SyncFailureKind.rateLimited,
          retryAt: now.add(const Duration(minutes: 5)),
        ),
      );
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(
        find.text(t.accountSyncRateLimitedIn(t.accountWaitMinutes(5))),
        findsOneWidget,
      );
      expect(find.text(t.accountSyncFailed), findsNothing);
    });

    testWidgets('the rate limit text exists in es and ca', (tester) async {
      sync = FakeSyncController(
        SyncStatus(
          failure: SyncFailureKind.rateLimited,
          retryAt: now.add(const Duration(seconds: 90)),
        ),
      );
      await openSettings(tester, FakeAccountRepository(signedIn), locale: 'ca');
      final t = l10nOf('ca');
      expect(
        find.text(t.accountSyncRateLimitedIn(t.accountWaitSeconds(90))),
        findsOneWidget,
      );
    });

    testWidgets('a queue that cannot fully sync says so', (tester) async {
      sync = FakeSyncController(
        SyncStatus(lastSyncedAt: now, queuePartial: true),
      );
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(find.text(t.accountSyncedJustNow), findsOneWidget);
      expect(find.text(t.accountSyncPartial), findsOneWidget);
    });

    testWidgets('Sync now asks the controller', (tester) async {
      await openSettings(tester, FakeAccountRepository(signedIn));
      await tester.tap(find.text(l10nOf('en').accountSyncNow));
      await tester.pump();
      expect(sync.syncNows, 1);
    });

    final relative = <String, Map<Duration, String Function(AppLocalizations)>>{
      'en': {
        const Duration(seconds: 30): (t) => t.accountSyncedJustNow,
        const Duration(minutes: 1): (t) => t.accountSyncedMinutesAgo(1),
        const Duration(minutes: 5): (t) => t.accountSyncedMinutesAgo(5),
        const Duration(minutes: 59, seconds: 59): (t) =>
            t.accountSyncedMinutesAgo(59),
        const Duration(hours: 1): (t) => t.accountSyncedHoursAgo(1),
        const Duration(hours: 3): (t) => t.accountSyncedHoursAgo(3),
        const Duration(hours: 23, minutes: 59): (t) =>
            t.accountSyncedHoursAgo(23),
        const Duration(days: 1): (t) => t.accountSyncedDaysAgo(1),
        const Duration(days: 3): (t) => t.accountSyncedDaysAgo(3),
      },
      'es': {
        const Duration(minutes: 1): (t) => t.accountSyncedMinutesAgo(1),
        const Duration(hours: 3): (t) => t.accountSyncedHoursAgo(3),
        const Duration(days: 1): (t) => t.accountSyncedDaysAgo(1),
      },
      'ca': {
        const Duration(minutes: 5): (t) => t.accountSyncedMinutesAgo(5),
        const Duration(hours: 1): (t) => t.accountSyncedHoursAgo(1),
        const Duration(days: 3): (t) => t.accountSyncedDaysAgo(3),
      },
    };
    relative.forEach((locale, cases) {
      cases.forEach((age, text) {
        testWidgets('$locale: synced $age ago', (tester) async {
          sync = FakeSyncController(
            SyncStatus(lastSyncedAt: now.subtract(age)),
          );
          await openSettings(
            tester,
            FakeAccountRepository(signedIn),
            locale: locale,
          );
          expect(find.text(text(l10nOf(locale))), findsOneWidget);
        });
      });
    });

    testWidgets('relative times use ICU plurals in every language', (
      tester,
    ) async {
      for (final locale in ['en', 'es', 'ca']) {
        final t = l10nOf(locale);
        expect(
          t.accountSyncedMinutesAgo(1),
          isNot(t.accountSyncedMinutesAgo(2)),
        );
        expect(t.accountSyncedHoursAgo(1), isNot(t.accountSyncedHoursAgo(2)));
        expect(t.accountSyncedDaysAgo(1), isNot(t.accountSyncedDaysAgo(2)));
        expect(t.accountSyncedMinutesAgo(2), contains('2'));
      }
    });

    testWidgets('the text ages while the screen is open', (tester) async {
      var clock = now;
      sync = FakeSyncController(SyncStatus(lastSyncedAt: now));
      await openSettings(
        tester,
        FakeAccountRepository(signedIn),
        clock: () => clock,
      );
      final t = l10nOf('en');
      expect(find.text(t.accountSyncedJustNow), findsOneWidget);
      clock = now.add(const Duration(minutes: 10));
      await tester.pump(const Duration(seconds: 31));
      expect(find.text(t.accountSyncedMinutesAgo(10)), findsOneWidget);
    });

    testWidgets('a time in the future reads as just now', (tester) async {
      sync = FakeSyncController(
        SyncStatus(lastSyncedAt: now.add(const Duration(minutes: 5))),
      );
      await openSettings(tester, FakeAccountRepository(signedIn));
      expect(find.text(l10nOf('en').accountSyncedJustNow), findsOneWidget);
    });
  });

  group('signed out', () {
    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('$locale: the prompt promises sync between devices', (
        tester,
      ) async {
        await openSettings(tester, FakeAccountRepository(), locale: locale);
        final t = l10nOf(locale);
        expect(find.text(t.accountSignInPrompt), findsOneWidget);
        expect(find.text(t.accountSyncNow), findsNothing);
      });
    }

    testWidgets('en prompt wording', (tester) async {
      expect(
        l10nOf('en').accountSignInPrompt,
        'Sign in to sync your library between devices',
      );
    });
  });

  group('an unreadable keychain', () {
    testWidgets('is not shown as signed out; Try again reads it again', (
      tester,
    ) async {
      final account = FakeAccountRepository(const AccountUnreadable())
        ..stateOnNextWatch = null;
      await openSettings(tester, account);
      final t = l10nOf('en');
      expect(find.text(t.accountUnreadable), findsOneWidget);
      expect(find.text(t.accountSignInPrompt), findsNothing);
      expect(find.text(t.accountSignOut), findsNothing);
      final before = account.watches;
      account.stateOnNextWatch = signedIn;
      await tester.tap(find.text(t.accountUnreadableRetry));
      await tester.pumpAndSettle();
      expect(account.watches, greaterThan(before));
      expect(find.text(t.accountUnreadable), findsNothing);
      expect(find.text(t.accountSignedInAs('ana@example.com')), findsOneWidget);
    });
  });

  group('Back during a sign-in', () {
    testWidgets('leaves nothing signed in when the answer arrives later', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await openSettings(tester, account);
      final t = l10nOf('en');
      await tester.tap(find.widgetWithText(FilledButton, t.accountSignIn));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ana@example.com');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, t.accountSendCode));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();
      final answer = Completer<void>();
      account.gate = answer.future;
      await tester.tap(find.widgetWithText(FilledButton, t.accountSignIn));
      await tester.pump();
      expect(account.signIns, hasLength(1));

      await tester.pageBack(); // to the email screen
      answer.complete(); // the answer arrives while the pop animates
      await tester.pumpAndSettle();

      expect(await account.watch().first, const SignedOut());
      await tester.pageBack(); // to Settings
      await tester.pumpAndSettle();
      expect(find.text(t.accountSignInPrompt), findsOneWidget);
      expect(find.text(t.accountSignedInAs('ana@example.com')), findsNothing);
    });

    testWidgets('a sign-in that is not abandoned still works', (tester) async {
      final account = FakeAccountRepository();
      await openSettings(tester, account);
      final t = l10nOf('en');
      await tester.tap(find.widgetWithText(FilledButton, t.accountSignIn));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ana@example.com');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, t.accountSendCode));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, t.accountSignIn));
      await tester.pumpAndSettle();
      expect(find.text(t.accountSignedInAs('ana@example.com')), findsOneWidget);
    });
  });

  group('a block of the server (S2.2 of laliga-block-notice)', () {
    const blocked = SyncStatus(
      failure: SyncFailureKind.network,
      block: BlockNotice(['Movistar', 'DIGI']),
    );

    testWidgets('the account details say so and Why? opens the page', (
      tester,
    ) async {
      sync = FakeSyncController(blocked);
      final opener = FakeExternalLinkOpener();
      await openSettings(
        tester,
        FakeAccountRepository(signedIn),
        opener: opener,
      );
      final t = l10nOf('en');
      expect(
        find.text(
          "Not synced because of LaLiga's blocks of Cloudflare IPs on "
          'Movistar, DIGI. Syncs on its own when they end.',
        ),
        findsOneWidget,
      );
      expect(find.text(t.accountSyncFailed), findsNothing);
      await tester.tap(find.text(t.accountBlockedWhy));
      await tester.pump();
      expect(opener.opened, ['https://blackholecast.com/blocks/']);
    });

    testWidgets('the You card says so too, with the Why? action', (
      tester,
    ) async {
      sync = FakeSyncController(blocked);
      final opener = FakeExternalLinkOpener();
      await pumpApp(
        tester,
        FakePodcastRepository(),
        sync: sync,
        overrides: [
          accountRepositoryProvider.overrideWithValue(
            FakeAccountRepository(signedIn),
          ),
          accountsAvailableProvider.overrideWithValue(true),
          externalLinkOpenerProvider.overrideWithValue(opener),
        ],
      );
      await openTab(tester, ShellTab.you);
      final t = l10nOf('en');
      final card = find.byKey(const ValueKey('you-account-card'));
      expect(
        find.descendant(
          of: card,
          matching: find.text(t.accountSyncBlocked('Movistar, DIGI')),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: card, matching: find.text(t.accountBlockedWhy)),
      );
      await tester.pump();
      expect(opener.opened, ['https://blackholecast.com/blocks/']);
    });

    testWidgets('no ISP names: the variant without names', (tester) async {
      sync = FakeSyncController(
        const SyncStatus(
          failure: SyncFailureKind.network,
          block: BlockNotice([]),
        ),
      );
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(find.text(t.accountSyncBlockedNoIsps), findsOneWidget);
      expect(t.accountSyncBlockedNoIsps, isNot(contains('{')));
    });

    for (final (locale, url) in [
      ('es', 'https://blackholecast.com/es/bloqueos/'),
      ('ca', 'https://blackholecast.com/ca/bloquejos/'),
    ]) {
      testWidgets('$locale: localized text and its own page', (tester) async {
        sync = FakeSyncController(blocked);
        final opener = FakeExternalLinkOpener();
        await openSettings(
          tester,
          FakeAccountRepository(signedIn),
          locale: locale,
          opener: opener,
        );
        final t = l10nOf(locale);
        expect(
          find.text(t.accountSyncBlocked('Movistar, DIGI')),
          findsOneWidget,
        );
        expect(t.accountSyncBlocked('X'), contains('LaLiga'));
        await tester.tap(find.text(t.accountBlockedWhy));
        await tester.pump();
        expect(opener.opened, [url]);
      });
    }

    testWidgets('without a block the plain failure has no Why?', (
      tester,
    ) async {
      sync = FakeSyncController(
        const SyncStatus(failure: SyncFailureKind.network),
      );
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      expect(find.text(t.accountSyncFailed), findsOneWidget);
      expect(find.text(t.accountBlockedWhy), findsNothing);
    });

    testWidgets('the notice goes when the sync works again', (tester) async {
      sync = FakeSyncController(blocked);
      await openSettings(tester, FakeAccountRepository(signedIn));
      final t = l10nOf('en');
      sync.emit(SyncStatus(lastSyncedAt: now));
      await tester.pumpAndSettle();
      expect(find.text(t.accountSyncBlocked('Movistar, DIGI')), findsNothing);
      expect(find.text(t.accountBlockedWhy), findsNothing);
      expect(find.text(t.accountSyncedJustNow), findsOneWidget);
    });
  });

  group('layout', () {
    for (final locale in ['en', 'es', 'ca']) {
      testWidgets('$locale: every sync state fits a 320-point-wide screen', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final states = [
          const SyncStatus(syncing: true),
          const SyncStatus(failure: SyncFailureKind.network),
          const SyncStatus(
            failure: SyncFailureKind.network,
            block: BlockNotice(['Movistar', 'DIGI', 'MásMóvil', 'Orange']),
          ),
          const SyncStatus(failure: SyncFailureKind.unauthorized),
          SyncStatus(
            failure: SyncFailureKind.rateLimited,
            retryAt: now.add(const Duration(minutes: 30)),
          ),
          SyncStatus(lastSyncedAt: now, queuePartial: true),
          SyncStatus(lastSyncedAt: now.subtract(const Duration(minutes: 59))),
          SyncStatus(lastSyncedAt: now.subtract(const Duration(hours: 23))),
          SyncStatus(lastSyncedAt: now.subtract(const Duration(days: 12))),
          const SyncStatus(),
        ];
        sync = FakeSyncController(states.first);
        await openSettings(
          tester,
          FakeAccountRepository(
            const SignedIn(
              email: 'a-fairly-long-address@subdomain.example.com',
            ),
          ),
          locale: locale,
        );
        for (final status in states) {
          sync.emit(status);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$status');
        }
      });

      testWidgets(
        '$locale: the unreadable state fits a 320-point-wide screen',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await openSettings(
            tester,
            FakeAccountRepository(const AccountUnreadable()),
            locale: locale,
          );
          expect(tester.takeException(), isNull);
          expect(
            find.text(l10nOf(locale).accountUnreadableRetry),
            findsOneWidget,
          );
        },
      );
    }
  });
}
