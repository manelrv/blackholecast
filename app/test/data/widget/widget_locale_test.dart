import 'dart:ui' show Locale;

import 'package:blackholecast/data/widget/widget_locale.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first supported device language wins', () {
    expect(
      widgetLocalizationsFor([const Locale('fr'), const Locale('ca', 'ES')])
          .widgetNothingPlaying,
      'Res en reproducció',
    );
    expect(
      widgetLocalizationsFor([const Locale('es', 'MX')]).widgetPaused,
      'En pausa',
    );
  });

  test('no supported language gets what the app itself shows', () {
    // The app resolves its language with Flutter's default, which falls back
    // to the first supported locale; the widget must agree with it.
    final app = lookupAppLocalizations(AppLocalizations.supportedLocales.first);
    expect(
      widgetLocalizationsFor([const Locale('ja')]).widgetNothingPlaying,
      app.widgetNothingPlaying,
    );
    expect(
      widgetLocalizationsFor(null).widgetNothingPlaying,
      app.widgetNothingPlaying,
    );
  });

  test(
    'the stream starts with the current language and follows changes',
    () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.platformDispatcher.localesTestValue = [const Locale('es')];
      addTearDown(binding.platformDispatcher.clearLocalesTestValue);
      final got = <String>[];
      final sub = deviceWidgetLabels().listen((l) => got.add(l.widgetUpNext));
      await pumpEventQueue();
      binding.platformDispatcher.localesTestValue = [const Locale('ca')];
      await pumpEventQueue();
      await sub.cancel();
      expect(got, ['A continuación', 'A continuació']);
    },
  );
}
