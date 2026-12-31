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

  test('no supported language gets English, as the app itself does', () {
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      widgetLocalizationsFor([const Locale('ja')]).widgetNothingPlaying,
      en.widgetNothingPlaying,
    );
    expect(
      widgetLocalizationsFor(null).widgetNothingPlaying,
      en.widgetNothingPlaying,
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
