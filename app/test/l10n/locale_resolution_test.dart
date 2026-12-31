import 'package:blackholecast/app/startup_error.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/l10n/locale_resolution.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Locale, MaterialApp;

void main() {
  const supported = [Locale('ca'), Locale('en'), Locale('es')];
  final cases = <String, (List<Locale>?, Locale)>{
    'pl only -> en': ([const Locale('pl', 'PL')], const Locale('en')),
    '[pl, en] -> en': (
      [const Locale('pl'), const Locale('en')],
      const Locale('en'),
    ),
    '[pl, es] -> es': (
      [const Locale('pl'), const Locale('es')],
      const Locale('es'),
    ),
    'ca -> ca': ([const Locale('ca')], const Locale('ca')),
    'es-MX -> es': ([const Locale('es', 'MX')], const Locale('es')),
    'empty -> en': (const <Locale>[], const Locale('en')),
    'null -> en': (null, const Locale('en')),
  };
  for (final e in cases.entries) {
    test('resolveAppLocale: ${e.key}', () {
      expect(resolveAppLocale(e.value.$1, supported), e.value.$2);
    });
  }

  test('the app languages are the ones resolved against', () {
    expect(resolveSupportedAppLocale([const Locale('pl')]), const Locale('en'));
    expect(AppLocalizations.supportedLocales, containsAll(supported));
  });

  testWidgets('the window speaks English on a Polish-only phone', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = [const Locale('pl', 'PL')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const StartupErrorApp(error: 'x'));
    await tester.pumpAndSettle();
    expect(find.text('BlackholeCast could not start'), findsOneWidget);
  });

  testWidgets('a Polish phone with Spanish second speaks Spanish', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = [
      const Locale('pl'),
      const Locale('es'),
    ];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const StartupErrorApp(error: 'x'));
    await tester.pumpAndSettle();
    expect(find.text('BlackholeCast no pudo iniciarse'), findsOneWidget);
  });

  testWidgets('BlackholeCastApp resolves the language with the same rule', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      app.localeListResolutionCallback!([
        const Locale('pl'),
      ], app.supportedLocales),
      const Locale('en'),
    );
  });
}
