import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/about_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_external_link_opener.dart';

void main() {
  // label, address: the policy page in the app's language (T14, S14).
  const policy = <String, (String, String)>{
    'en': ('Privacy policy', 'https://blackholecast.com/privacy/'),
    'es': (
      'Política de privacidad',
      'https://blackholecast.com/es/privacidad/',
    ),
    'ca': ('Política de privadesa', 'https://blackholecast.com/ca/privadesa/'),
  };

  Future<FakeExternalLinkOpener> pump(
    WidgetTester tester,
    Locale locale,
  ) async {
    final opener = FakeExternalLinkOpener();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [externalLinkOpenerProvider.overrideWithValue(opener)],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SingleChildScrollView(child: AboutRows())),
        ),
      ),
    );
    return opener;
  }

  for (final lang in policy.keys) {
    testWidgets('$lang: the privacy policy row opens the $lang page', (
      tester,
    ) async {
      final (label, url) = policy[lang]!;
      final opener = await pump(tester, Locale(lang));
      expect(find.text(label), findsOneWidget);
      expect(opener.opened, isEmpty);
      await tester.tap(find.text(label));
      await tester.pump();
      expect(opener.opened, [url]);
    });
  }

  test('any other language gets the English page', () {
    expect(
      privacyPolicyUrl(const Locale('fr')),
      'https://blackholecast.com/privacy/',
    );
  });
}
