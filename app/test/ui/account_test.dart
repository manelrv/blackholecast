import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:async';

import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/block_status.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/account_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_account_repository.dart';
import '../support/fake_block_status_source.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// The clock of the countdown: tests move it together with the fake timers.
var fakeNow = DateTime.utc(2026, 11, 20, 12);

Future<void> advance(WidgetTester tester, Duration duration) async {
  fakeNow = fakeNow.add(duration);
  await tester.pump(duration);
}

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

Future<void> openSettings(
  WidgetTester tester,
  FakeAccountRepository account, {
  String locale = 'en',
  bool available = true,
  FakeBlockStatusSource? blocks,
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [
      accountRepositoryProvider.overrideWithValue(account),
      accountClockProvider.overrideWithValue(() => fakeNow),
      accountsAvailableProvider.overrideWithValue(available),
      if (blocks != null) blockStatusSourceProvider.overrideWithValue(blocks),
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

Future<void> tapSignIn(WidgetTester tester, [String locale = 'en']) async {
  await tester.tap(
    find.widgetWithText(FilledButton, l10nOf(locale).accountSignIn),
  );
  await tester.pumpAndSettle();
}

Future<void> typeInto(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
}

Future<void> tapButton(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

/// Signs in through the UI as ana@example.com up to the code screen.
Future<void> reachCodeScreen(
  WidgetTester tester,
  FakeAccountRepository account, {
  String locale = 'en',
}) async {
  await openSettings(tester, account, locale: locale);
  await tapSignIn(tester, locale);
  await typeInto(tester, 'ana@example.com');
  await tapButton(tester, l10nOf(locale).accountSendCode);
}

void main() {
  final l10n = l10nOf('en');

  setUp(() => fakeNow = DateTime.utc(2026, 11, 20, 12));

  group('Account section', () {
    testWidgets('the account details, signed out, offer sign-in', (
      tester,
    ) async {
      await openSettings(tester, FakeAccountRepository());
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('account-title')), findsOneWidget);
      expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, l10n.accountSignIn),
        findsOneWidget,
      );
      expect(find.text(l10n.accountSignOut), findsNothing);
    });

    testWidgets('a build without a server explains accounts are unavailable', (
      tester,
    ) async {
      await openSettings(tester, FakeAccountRepository(), available: false);
      expect(find.text(l10n.settingsAccount), findsOneWidget);
      expect(find.text(l10n.accountUnavailable), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, l10n.accountSignIn),
        findsNothing,
      );
    });

    testWidgets('signed in shows the email, Sign out and Delete account', (
      tester,
    ) async {
      await openSettings(
        tester,
        FakeAccountRepository(const SignedIn(email: 'ana@example.com')),
      );
      expect(
        find.text(l10n.accountSignedInAs('ana@example.com')),
        findsOneWidget,
      );
      expect(find.text(l10n.accountSignOut), findsOneWidget);
      expect(find.text(l10n.accountDelete), findsOneWidget);
      expect(find.text(l10n.accountSignInPrompt), findsNothing);
    });

    testWidgets('follows the account state', (tester) async {
      final account = FakeAccountRepository();
      await openSettings(tester, account);
      account.emit(const SignedIn(email: 'b@example.com'));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.accountSignedInAs('b@example.com')),
        findsOneWidget,
      );
    });
  });

  group('sign in', () {
    testWidgets('the email screen validates before sending', (tester) async {
      final account = FakeAccountRepository();
      await openSettings(tester, account);
      await tapSignIn(tester);
      expect(find.text(l10n.accountEmailExplain), findsOneWidget);

      await tapButton(tester, l10n.accountSendCode);
      expect(find.text(l10n.accountEmailInvalid), findsOneWidget);
      await typeInto(tester, 'not-an-email');
      await tapButton(tester, l10n.accountSendCode);
      expect(find.text(l10n.accountEmailInvalid), findsOneWidget);
      expect(account.codeRequests, isEmpty);
    });

    testWidgets(
      'sends the code in the app language and opens the code screen',
      (tester) async {
        final account = FakeAccountRepository();
        await reachCodeScreen(tester, account, locale: 'es');
        expect(account.codeRequests, [('ana@example.com', 'es')]);
        expect(
          find.text(l10nOf('es').accountCodeSentTo('ana@example.com')),
          findsOneWidget,
        );
      },
    );

    testWidgets('a wrong-format code is rejected before sending', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      await typeInto(tester, '123');
      await tapButton(tester, l10n.accountSignIn);
      expect(find.text(l10n.accountCodeInvalid), findsOneWidget);
      expect(account.signIns, isEmpty);
    });

    testWidgets('the code field takes only 6 digits', (tester) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      await typeInto(tester, '12ab34567890');
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '123456');
      expect(field.keyboardType, TextInputType.number);
      expect(field.inputFormatters, isNotEmpty);
      expect(field.autofillHints, contains(AutofillHints.oneTimeCode));
    });

    testWidgets('signing in closes the flow and shows the account', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      await typeInto(tester, '123456');
      await tapButton(tester, l10n.accountSignIn);
      expect(account.signIns, [('ana@example.com', '123456')]);
      // The flow closes onto the account details it was opened from.
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(
        find.text(l10n.accountSignedInAs('ana@example.com')),
        findsOneWidget,
      );
    });

    testWidgets('Use a different email goes back to the email screen', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      await tester.tap(find.text(l10n.accountUseDifferentEmail));
      await tester.pumpAndSettle();
      expect(find.text(l10n.accountEmailExplain), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('the back button leaves the account section signed out', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await openSettings(tester, account);
      await tapSignIn(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
    });

    final requestErrors = <AccountFailureKind, String>{
      AccountFailureKind.invalidEmail: l10n.accountErrorInvalidEmail,
      AccountFailureKind.mailUnavailable: l10n.accountErrorMailUnavailable,
      AccountFailureKind.accountsUnavailable:
          l10n.accountErrorAccountsUnavailable,
      AccountFailureKind.mailFailed: l10n.accountErrorMailFailed,
      AccountFailureKind.network: l10n.accountErrorNetwork,
      AccountFailureKind.unknown: l10n.accountErrorUnknown,
    };
    for (final kind in AccountFailureKind.values) {
      if (kind == AccountFailureKind.rateLimited) continue;
      final expected = requestErrors[kind];
      if (expected == null) continue;
      testWidgets('requesting a code: $kind shows its message and stays', (
        tester,
      ) async {
        final account = FakeAccountRepository()
          ..requestCodeError = AccountException(kind);
        await openSettings(tester, account);
        await tapSignIn(tester);
        await typeInto(tester, 'ana@example.com');
        await tapButton(tester, l10n.accountSendCode);
        expect(find.text(expected), findsOneWidget);
        expect(find.text(l10n.accountEmailExplain), findsOneWidget);
      });
    }

    testWidgets('requesting a code: unreachable during a block says so', (
      tester,
    ) async {
      final blocks = FakeBlockStatusSource(
        const BlockNotice(['Movistar', 'DIGI']),
      );
      final account = FakeAccountRepository()
        ..requestCodeError = const AccountException(AccountFailureKind.network);
      await openSettings(tester, account, blocks: blocks);
      await tapSignIn(tester);
      await typeInto(tester, 'ana@example.com');
      await tapButton(tester, l10n.accountSendCode);
      expect(blocks.asked, 1);
      expect(
        find.text(l10n.accountErrorBlocked('Movistar, DIGI')),
        findsOneWidget,
      );
      expect(find.text(l10n.accountErrorNetwork), findsNothing);
      expect(find.text(l10n.accountEmailExplain), findsOneWidget);
    });

    testWidgets('requesting a code: a block with no ISP names', (tester) async {
      final blocks = FakeBlockStatusSource(const BlockNotice([]));
      final account = FakeAccountRepository()
        ..requestCodeError = const AccountException(AccountFailureKind.network);
      await openSettings(tester, account, blocks: blocks);
      await tapSignIn(tester);
      await typeInto(tester, 'ana@example.com');
      await tapButton(tester, l10n.accountSendCode);
      expect(find.text(l10n.accountErrorBlockedNoIsps), findsOneWidget);
    });

    testWidgets('requesting a code: unreachable and no block, plain message', (
      tester,
    ) async {
      final blocks = FakeBlockStatusSource();
      final account = FakeAccountRepository()
        ..requestCodeError = const AccountException(AccountFailureKind.network);
      await openSettings(tester, account, blocks: blocks);
      await tapSignIn(tester);
      await typeInto(tester, 'ana@example.com');
      await tapButton(tester, l10n.accountSendCode);
      expect(find.text(l10n.accountErrorNetwork), findsOneWidget);
    });

    testWidgets('requesting a code: other errors never ask for the status', (
      tester,
    ) async {
      final blocks = FakeBlockStatusSource(const BlockNotice([]));
      final account = FakeAccountRepository()
        ..requestCodeError = const AccountException(
          AccountFailureKind.mailFailed,
        );
      await openSettings(tester, account, blocks: blocks);
      await tapSignIn(tester);
      await typeInto(tester, 'ana@example.com');
      await tapButton(tester, l10n.accountSendCode);
      expect(blocks.asked, 0);
      expect(find.text(l10n.accountErrorMailFailed), findsOneWidget);
    });

    testWidgets('requesting a code: rate limited says how long to wait', (
      tester,
    ) async {
      final account = FakeAccountRepository()
        ..requestCodeError = const AccountException(
          AccountFailureKind.rateLimited,
          retryAfter: Duration(seconds: 90),
        );
      await openSettings(tester, account);
      await tapSignIn(tester);
      await typeInto(tester, 'ana@example.com');
      await tapButton(tester, l10n.accountSendCode);
      expect(
        find.text(l10n.accountErrorRateLimitedIn(l10n.accountWaitSeconds(90))),
        findsOneWidget,
      );
    });

    final signInErrors = <AccountFailureKind, String>{
      AccountFailureKind.invalidCode: l10n.accountErrorInvalidCode,
      AccountFailureKind.codeExpired: l10n.accountErrorCodeExpired,
      AccountFailureKind.tooManyAttempts: l10n.accountErrorTooManyAttempts,
      AccountFailureKind.accountsUnavailable:
          l10n.accountErrorAccountsUnavailable,
      AccountFailureKind.network: l10n.accountErrorNetwork,
      AccountFailureKind.unknown: l10n.accountErrorUnknown,
    };
    signInErrors.forEach((kind, expected) {
      testWidgets('signing in: $kind shows its message and stays', (
        tester,
      ) async {
        final account = FakeAccountRepository()
          ..signInError = AccountException(kind);
        await reachCodeScreen(tester, account);
        await typeInto(tester, '123456');
        await tapButton(tester, l10n.accountSignIn);
        expect(find.text(expected), findsOneWidget);
        expect(
          find.text(l10n.accountCodeSentTo('ana@example.com')),
          findsOneWidget,
        );
      });
    });

    testWidgets('controls are disabled while a request is in flight', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      final gate = Completer<void>();
      account.gate = gate.future;
      await typeInto(tester, '123456');
      await tester.tap(find.widgetWithText(FilledButton, l10n.accountSignIn));
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.accountSignIn),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(account.signIns, hasLength(1));
      gate.complete();
      await tester.pumpAndSettle();
    });
  });

  group('resend', () {
    testWidgets('Resend code asks again and confirms', (tester) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      await tester.tap(find.text(l10n.accountResendCode));
      await tester.pumpAndSettle();
      expect(account.codeRequests, [
        ('ana@example.com', 'en'),
        ('ana@example.com', 'en'),
      ]);
      expect(find.text(l10n.accountCodeResent), findsOneWidget);
    });

    testWidgets('rate limited: counts down, then enables the button again', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      account.requestCodeError = const AccountException(
        AccountFailureKind.rateLimited,
        retryAfter: Duration(seconds: 3),
      );
      await tester.tap(find.text(l10n.accountResendCode));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.accountResendCountdown(3)), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byType(TextButton).first).onPressed,
        isNull,
      );
      await advance(tester, const Duration(seconds: 1));
      expect(find.text(l10n.accountResendCountdown(2)), findsOneWidget);
      await advance(tester, const Duration(seconds: 1));
      expect(find.text(l10n.accountResendCountdown(1)), findsOneWidget);
      expect(l10n.accountResendCountdown(1), contains('1 second'));
      await advance(tester, const Duration(seconds: 1));
      expect(find.text(l10n.accountResendCode), findsOneWidget);
      account.requestCodeError = null;
      await tester.tap(find.text(l10n.accountResendCode));
      await tester.pumpAndSettle();
      expect(account.codeRequests, hasLength(3));
    });

    testWidgets(
      'the countdown follows the clock, so a suspension does not stretch it',
      (tester) async {
        final account = FakeAccountRepository();
        await reachCodeScreen(tester, account);
        account.requestCodeError = const AccountException(
          AccountFailureKind.rateLimited,
          retryAfter: Duration(seconds: 100),
        );
        await tester.tap(find.text(l10n.accountResendCode));
        await tester.pump();
        await tester.pump();
        expect(find.text(l10n.accountResendCountdown(100)), findsOneWidget);
        // The app is suspended for 98 s: no timer fires, the clock moves on.
        fakeNow = fakeNow.add(const Duration(seconds: 98));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(l10n.accountResendCountdown(2)), findsOneWidget);
        await advance(tester, const Duration(seconds: 2));
        expect(find.text(l10n.accountResendCode), findsOneWidget);
      },
    );

    testWidgets('long waits count in minutes', (tester) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      account.requestCodeError = const AccountException(
        AccountFailureKind.rateLimited,
        retryAfter: Duration(seconds: 125),
      );
      await tester.tap(find.text(l10n.accountResendCode));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.accountResendCountdownMinutes(3)), findsOneWidget);
      expect(l10n.accountResendCountdownMinutes(3), contains('3 minutes'));
    });

    testWidgets('leaving the screen cancels the countdown timer', (
      tester,
    ) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      account.requestCodeError = const AccountException(
        AccountFailureKind.rateLimited,
        retryAfter: Duration(seconds: 30),
      );
      await tester.tap(find.text(l10n.accountResendCode));
      await tester.pump();
      await tester.pump();
      await tester.pageBack();
      await tester
          .pumpAndSettle(); // Fails with a pending timer if not cancelled.
      expect(tester.takeException(), isNull);
    });

    testWidgets('other resend failures show their message', (tester) async {
      final account = FakeAccountRepository();
      await reachCodeScreen(tester, account);
      account.requestCodeError = const AccountException(
        AccountFailureKind.mailFailed,
      );
      await tester.tap(find.text(l10n.accountResendCode));
      await tester.pumpAndSettle();
      expect(find.text(l10n.accountErrorMailFailed), findsOneWidget);
      expect(find.text(l10n.accountResendCode), findsOneWidget);
    });
  });

  group('sign out and delete', () {
    const signedIn = SignedIn(email: 'ana@example.com');

    testWidgets('Sign out signs out and shows the sign-in prompt', (
      tester,
    ) async {
      final account = FakeAccountRepository(signedIn);
      await openSettings(tester, account);
      await tester.tap(find.text(l10n.accountSignOut));
      await tester.pumpAndSettle();
      expect(account.signOuts, 1);
      expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
    });

    testWidgets('a failed sign out says so and stays signed in', (
      tester,
    ) async {
      final account = FakeAccountRepository(signedIn)
        ..signOutError = const AccountException(AccountFailureKind.unknown);
      await openSettings(tester, account);
      await tester.tap(find.text(l10n.accountSignOut));
      await tester.pumpAndSettle();
      expect(find.text(l10n.accountErrorUnknown), findsOneWidget);
      expect(
        find.text(l10n.accountSignedInAs('ana@example.com')),
        findsOneWidget,
      );
    });

    testWidgets('Delete account asks first, saying what is deleted and kept', (
      tester,
    ) async {
      final account = FakeAccountRepository(signedIn);
      await openSettings(tester, account);
      await tester.tap(find.text(l10n.accountDelete));
      await tester.pumpAndSettle();
      expect(find.text(l10n.accountDeleteTitle), findsOneWidget);
      expect(find.text(l10n.accountDeleteBody), findsOneWidget);
      expect(account.deletes, 0);

      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();
      expect(account.deletes, 0);
      expect(
        find.text(l10n.accountSignedInAs('ana@example.com')),
        findsOneWidget,
      );
    });

    testWidgets('confirming deletes the account and signs out', (tester) async {
      final account = FakeAccountRepository(signedIn);
      await openSettings(tester, account);
      await tester.tap(find.text(l10n.accountDelete));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.accountDeleteConfirm),
      );
      await tester.pumpAndSettle();
      expect(account.deletes, 1);
      expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
    });

    testWidgets(
      'a failed deletion says it could not be confirmed and keeps the account',
      (tester) async {
        final account = FakeAccountRepository(signedIn)
          ..deleteError = const AccountException(AccountFailureKind.network);
        await openSettings(tester, account);
        await tester.tap(find.text(l10n.accountDelete));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(FilledButton, l10n.accountDeleteConfirm),
        );
        await tester.pumpAndSettle();
        expect(find.text(l10n.accountDeleteUnconfirmed), findsOneWidget);
        expect(
          find.text(l10n.accountSignedInAs('ana@example.com')),
          findsOneWidget,
        );
      },
    );

    Future<void> confirmDelete(WidgetTester tester) async {
      await tester.tap(find.text(l10n.accountDelete));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.accountDeleteConfirm),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a confirmed deletion says so and signs out', (tester) async {
      final account = FakeAccountRepository(signedIn);
      await openSettings(tester, account);
      await confirmDelete(tester);
      expect(find.text(l10n.accountDeleted), findsOneWidget);
      expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
    });

    testWidgets(
      'a dead session signs out and says the deletion may have gone through',
      (tester) async {
        final account = FakeAccountRepository(signedIn)
          ..deleteResult = DeleteAccountResult.sessionEnded;
        await openSettings(tester, account);
        await confirmDelete(tester);
        expect(find.text(l10n.accountSessionEnded), findsOneWidget);
        expect(find.text(l10n.accountSignInPrompt), findsOneWidget);
      },
    );

    testWidgets('a replacement session says nothing and stays', (tester) async {
      final account = FakeAccountRepository(signedIn)
        ..deleteResult = DeleteAccountResult.superseded;
      await openSettings(tester, account);
      await confirmDelete(tester);
      expect(find.text(l10n.accountDeleted), findsNothing);
      expect(find.text(l10n.accountSessionEnded), findsNothing);
      expect(
        find.text(l10n.accountSignedInAs('ana@example.com')),
        findsOneWidget,
      );
    });

    test('the delete messages exist in every language', () {
      for (final locale in ['en', 'es', 'ca']) {
        final t = lookupAppLocalizations(Locale(locale));
        expect(t.accountDeleted, isNotEmpty);
        expect(t.accountDeleteUnconfirmed, isNotEmpty);
        expect(t.accountSessionEnded, isNotEmpty);
        if (locale != 'en') {
          expect(t.accountDeleted, isNot(l10n.accountDeleted));
          expect(t.accountSessionEnded, isNot(l10n.accountSessionEnded));
        }
      }
    });
  });

  group('translations', () {
    for (final locale in ['es', 'ca']) {
      testWidgets('$locale: the account screens use the $locale strings', (
        tester,
      ) async {
        final t = l10nOf(locale);
        final account = FakeAccountRepository();
        await openSettings(tester, account, locale: locale);
        expect(find.text(t.settingsAccount), findsOneWidget);
        expect(t.settingsAccount, isNot(l10n.settingsAccount));
        expect(find.text(t.accountSignInPrompt), findsOneWidget);
        await tapSignIn(tester, locale);
        expect(find.text(t.accountEmailExplain), findsOneWidget);
        expect(t.accountEmailExplain, isNot(l10n.accountEmailExplain));
      });

      test('$locale: countdown plurals', () {
        final t = l10nOf(locale);
        expect(t.accountResendCountdown(1), isNot(t.accountResendCountdown(5)));
        expect(t.accountResendCountdown(5), contains('5'));
        expect(
          t.accountResendCountdownMinutes(1),
          isNot(t.accountResendCountdownMinutes(5)),
        );
        expect(t.accountWaitSeconds(1), isNot(t.accountWaitSeconds(2)));
        expect(t.accountWaitMinutes(1), isNot(t.accountWaitMinutes(2)));
      });
    }
  });

  group('layout', () {
    for (final locale in ['en', 'es', 'ca']) {
      testWidgets(
        '$locale: every account screen fits a 320-point-wide screen',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final t = l10nOf(locale);

          // Signed in, delete dialog.
          final signedIn = FakeAccountRepository(
            const SignedIn(
              email: 'a-fairly-long-address@subdomain.example.com',
            ),
          );
          await openSettings(tester, signedIn, locale: locale);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text(t.accountDelete));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(find.text(t.dialogCancel));
          await tester.pumpAndSettle();
        },
      );

      testWidgets(
        '$locale: the sign-in screens with errors and countdown fit',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final t = l10nOf(locale);
          final account = FakeAccountRepository()
            ..requestCodeError = const AccountException(
              AccountFailureKind.mailUnavailable,
            );
          await openSettings(tester, account, locale: locale);
          await tapSignIn(tester, locale);
          await typeInto(tester, 'a-fairly-long-address@subdomain.example.com');
          await tapButton(tester, t.accountSendCode);
          expect(find.text(t.accountErrorMailUnavailable), findsOneWidget);
          expect(tester.takeException(), isNull);

          account.requestCodeError = null;
          await tapButton(tester, t.accountSendCode);
          account.requestCodeError = const AccountException(
            AccountFailureKind.rateLimited,
            retryAfter: Duration(seconds: 125),
          );
          await tester.tap(find.text(t.accountResendCode));
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          await typeInto(tester, '12');
          await tapButton(tester, t.accountSignIn);
          expect(find.text(t.accountCodeInvalid), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
