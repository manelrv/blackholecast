import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/settings/about_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_external_link_opener.dart';

void main() {
  const kofi = 'https://ko-fi.com/blackholecast';

  Future<FakeExternalLinkOpener> pump(
    WidgetTester tester,
    TargetPlatform platform, {
    Locale locale = const Locale('en'),
  }) async {
    final opener = FakeExternalLinkOpener();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          externalLinkOpenerProvider.overrideWithValue(opener),
          platformServicesProvider.overrideWithValue(
            platformServicesFor(platform),
          ),
        ],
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

  for (final p in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$p: "Support the project" opens Ko-fi', (tester) async {
      final opener = await pump(tester, p);
      expect(find.text('Support the project'), findsOneWidget);
      expect(opener.opened, isEmpty);
      await tester.tap(find.text('Support the project'));
      await tester.pump();
      expect(opener.opened, [kofi]);
    });
  }

  for (final (lang, label) in [
    ('es', 'Apoyar el proyecto'),
    ('ca', 'Donar suport al projecte'),
  ]) {
    testWidgets('$lang: the row is translated', (tester) async {
      await pump(tester, TargetPlatform.linux, locale: Locale(lang));
      expect(find.text(label), findsOneWidget);
    });
  }

  for (final p in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    testWidgets('$p: no support row', (tester) async {
      await pump(tester, p);
      expect(find.text('Support the project'), findsNothing);
      expect(find.text('Privacy policy'), findsOneWidget);
    });
  }

  testWidgets('the privacy policy row still opens with the support row', (
    tester,
  ) async {
    final opener = await pump(tester, TargetPlatform.windows);
    await tester.tap(find.text('Privacy policy'));
    await tester.pump();
    expect(opener.opened, ['https://blackholecast.com/privacy/']);
  });
}
