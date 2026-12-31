import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/recent_errors.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_account_repository.dart';
import '../support/fake_mail_link_opener.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_recent_error_store.dart';
import '../support/fake_sync_controller.dart';
import '../support/pump_app.dart';

/// "Report a problem" (S2 of `odd/tasks/error-visibility.md`).
void main() {
  final now = DateTime.utc(2026, 12, 6, 10, 30, 15);
  AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

  Future<void> openSettings(
    WidgetTester tester,
    FakeMailLinkOpener mail, {
    String locale = 'en',
    FakeSyncController? sync,
    AccountState? account,
    FakeRecentErrorStore? errors,
  }) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      locale: locale,
      sync: sync,
      overrides: [
        mailLinkOpenerProvider.overrideWithValue(mail),
        recentErrorStoreProvider.overrideWithValue(
          errors ?? FakeRecentErrorStore(),
        ),
        accountClockProvider.overrideWithValue(() => now),
        platformDescriptionProvider.overrideWithValue('TestOS 1.2'),
        if (account != null) ...[
          accountRepositoryProvider.overrideWithValue(
            FakeAccountRepository(account),
          ),
          accountsAvailableProvider.overrideWithValue(true),
        ],
      ],
    );
    await openSettingsSection(
      tester,
      l(locale).settingsTitle,
      SettingsSection.accountAbout,
    );
  }

  Finder entry(String locale) =>
      find.widgetWithText(ListTile, l(locale).reportProblem);

  test('the entry is labelled in every language', () {
    expect(l('en').reportProblem, 'Report a problem');
    expect(l('es').reportProblem, 'Informar de un problema');
    expect(l('ca').reportProblem, "Informa d'un problema");
  });

  for (final locale in ['en', 'es', 'ca']) {
    testWidgets('Settings entry opens the mailto ($locale)', (tester) async {
      final mail = FakeMailLinkOpener();
      await openSettings(tester, mail, locale: locale);
      final t = l(locale);
      await tester.ensureVisible(entry(locale));
      await tester.tap(entry(locale));
      await tester.pumpAndSettle();
      expect(mail.opened, hasLength(1));
      final uri = Uri.parse(mail.opened.single);
      expect(uri.scheme, 'mailto');
      expect(uri.path, 'hola@blackholecast.com');
      expect(uri.queryParameters['subject'], t.reportProblemSubject);
      final body = uri.queryParameters['body']!;
      expect(body, startsWith('${t.reportProblemPrompt}\n\n\n\n'));
      expect(
        body,
        contains(
          '--- Diagnostics (you can edit or delete this) ---\n'
          'App: $appVersion ($appBuild)\n'
          'Platform: TestOS 1.2\n'
          'Language: $locale\n'
          'System language: en-US\n'
          'Server: none\n'
          'Signed in: no\n'
          'Last sync: never\n'
          'Block notice: none\n'
          'Time: 2026-12-06T10:30:15.000Z\n'
          'Recent errors (last 7 days, UTC): none',
        ),
      );
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('the recent errors are read when the report is built and listed '
      'by type and code only', (tester) async {
    final mail = FakeMailLinkOpener();
    final errors = FakeRecentErrorStore(
      now: () => DateTime.utc(2026, 12, 5, 8, 7),
    );
    await errors.record(source: ErrorSource.app, kind: 'FormatException');
    await errors.record(
      source: ErrorSource.player,
      kind: 'PlayerException',
      code: '-1',
    );
    await openSettings(tester, mail, errors: errors);
    await tester.ensureVisible(entry('en'));
    await tester.tap(entry('en'));
    await tester.pumpAndSettle();
    final body = Uri.parse(mail.opened.single).queryParameters['body']!;
    expect(
      body,
      endsWith(
        'Time: 2026-12-06T10:30:15.000Z\n'
        'Recent errors (last 7 days, UTC):\n'
        '2026-12-05 08:07 player PlayerException -1\n'
        '2026-12-05 08:07 app FormatException',
      ),
    );
  });

  testWidgets('without a mail app a dialog shows the diagnostics, the '
      'address and a Copy button', (tester) async {
    final mail = FakeMailLinkOpener(succeeds: false);
    await openSettings(tester, mail);
    final t = l('en');
    await tester.ensureVisible(entry('en'));
    await tester.tap(entry('en'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(t.reportProblemNoMailTitle), findsOneWidget);
    expect(find.textContaining('hola@blackholecast.com'), findsWidgets);
    expect(find.textContaining('App: $appVersion ($appBuild)'), findsOneWidget);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.text(t.reportProblemCopy));
    await tester.pumpAndSettle();
    expect(copied, startsWith('--- Diagnostics (you can edit or delete this)'));
    expect(copied, contains('Time: 2026-12-06T10:30:15.000Z'));
  });

  testWidgets('account details offer it only while the sync failed', (
    tester,
  ) async {
    final mail = FakeMailLinkOpener();
    final sync = FakeSyncController();
    await openSettings(
      tester,
      mail,
      sync: sync,
      account: const SignedIn(email: 'ana@example.com'),
    );
    final t = l('en');
    final row = find.widgetWithText(ListTile, t.settingsAccount);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    final report = find.byKey(const ValueKey('account-report-problem'));
    expect(report, findsNothing);
    sync.emit(
      SyncStatus(
        failure: SyncFailureKind.server,
        failureStatusCode: 502,
        failedAt: now,
      ),
    );
    await tester.pumpAndSettle();
    expect(report, findsOneWidget);
    await tester.tap(report);
    await tester.pumpAndSettle();
    final body = Uri.parse(mail.opened.single).queryParameters['body']!;
    expect(body, contains('Signed in: yes'));
    expect(
      body,
      contains(
        'Last sync: failed (server, http 502) at 2026-12-06T10:30:15.000Z',
      ),
    );
    expect(body, isNot(contains('ana@example.com')));
  });
}
