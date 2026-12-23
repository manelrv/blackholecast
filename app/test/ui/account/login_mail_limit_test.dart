import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/account/sign_in_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_block_status_source.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

Future<void> openSignInScreen(
  WidgetTester tester,
  FakeAccountRepository account, {
  String locale = 'en',
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [
      accountRepositoryProvider.overrideWithValue(account),
      blockStatusSourceProvider.overrideWithValue(FakeBlockStatusSource()),
    ],
  );
  final context = tester.element(find.byType(Scaffold).first);
  openSignIn(context);
  await tester.pumpAndSettle();
}

Future<void> sendCode(WidgetTester tester, String locale) async {
  await tester.enterText(find.byType(TextField), 'ana@example.com');
  await tester.pump();
  final button = find.widgetWithText(
    FilledButton,
    l10nOf(locale).accountSendCode,
  );
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  const en =
      "We can't send sign-in codes right now. Please try again tomorrow.";
  const es =
      'No podemos enviar códigos de acceso ahora mismo. Inténtalo de nuevo mañana.';
  const ca =
      "Ara mateix no podem enviar codis d'accés. Torna-ho a provar demà.";

  test('the three texts', () {
    expect(l10nOf('en').accountErrorLoginMailLimit, en);
    expect(l10nOf('es').accountErrorLoginMailLimit, es);
    expect(l10nOf('ca').accountErrorLoginMailLimit, ca);
  });

  for (final locale in ['en', 'es', 'ca']) {
    testWidgets('login_mail_limit shows the daily-budget text ($locale)', (
      tester,
    ) async {
      final account = FakeAccountRepository()
        ..requestCodeError = const AccountException(
          AccountFailureKind.loginMailLimit,
        );
      await openSignInScreen(tester, account, locale: locale);
      await sendCode(tester, locale);
      expect(
        find.text(l10nOf(locale).accountErrorLoginMailLimit),
        findsOneWidget,
      );
      expect(find.text(l10nOf(locale).accountEmailExplain), findsOneWidget);
    });
  }

  testWidgets('another 429 keeps the rate-limit message', (tester) async {
    final l10n = l10nOf('en');
    final account = FakeAccountRepository()
      ..requestCodeError = const AccountException(
        AccountFailureKind.rateLimited,
        retryAfter: Duration(seconds: 90),
      );
    await openSignInScreen(tester, account);
    await sendCode(tester, 'en');
    expect(
      find.text(l10n.accountErrorRateLimitedIn(l10n.accountWaitSeconds(90))),
      findsOneWidget,
    );
    expect(find.text(l10n.accountErrorLoginMailLimit), findsNothing);
  });

  testWidgets('a network failure keeps the connection message', (tester) async {
    final l10n = l10nOf('en');
    final account = FakeAccountRepository()
      ..requestCodeError = const AccountException(AccountFailureKind.network);
    await openSignInScreen(tester, account);
    await sendCode(tester, 'en');
    expect(find.text(l10n.accountErrorNetwork), findsOneWidget);
    expect(find.text(l10n.accountErrorLoginMailLimit), findsNothing);
  });
}
