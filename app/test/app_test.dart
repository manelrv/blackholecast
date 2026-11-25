import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_podcast_repository.dart';
import 'support/pump_app.dart';

void main() {
  group('library screen', () {
    final expected = {
      'en': 'Your podcasts will appear here.',
      'es': 'Tus podcasts aparecerán aquí.',
      'ca': 'Els teus podcasts apareixeran aquí.',
    };
    for (final MapEntry(key: code, value: text) in expected.entries) {
      testWidgets('shows the empty-library text in $code', (tester) async {
        await pumpApp(tester, FakePodcastRepository(), locale: code);

        // The library is titled "Library" in the redesign (S4), localized.
        final l10n = lookupAppLocalizations(Locale(code));
        expect(find.text(l10n.libraryTitle), findsWidgets);
        expect(find.text(text), findsOneWidget);
      });
    }
  });

  group('l10n', () {
    test('supports exactly en, es and ca', () {
      expect(
        AppLocalizations.supportedLocales.map((l) => l.languageCode).toSet(),
        {'en', 'es', 'ca'},
      );
    });

    test('ICU plurals resolve per locale', () {
      final en = lookupAppLocalizations(const Locale('en'));
      final es = lookupAppLocalizations(const Locale('es'));
      final ca = lookupAppLocalizations(const Locale('ca'));

      expect(
        [en.episodeCount(0), en.episodeCount(1), en.episodeCount(3)],
        ['No episodes', '1 episode', '3 episodes'],
      );
      expect(
        [es.episodeCount(0), es.episodeCount(1), es.episodeCount(3)],
        ['Ningún episodio', '1 episodio', '3 episodios'],
      );
      expect(
        [ca.episodeCount(0), ca.episodeCount(1), ca.episodeCount(3)],
        ['Cap episodi', '1 episodi', '3 episodis'],
      );
    });

    test('every ARB file defines every message of the template', () {
      Set<String> messageKeys(String code) {
        final file = File('lib/l10n/arb/app_$code.arb');
        final json =
            jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        return json.keys.where((k) => !k.startsWith('@')).toSet();
      }

      final template = messageKeys('en');
      expect(template, isNotEmpty);
      for (final code in ['es', 'ca']) {
        expect(
          messageKeys(code),
          template,
          reason: 'app_$code.arb is out of sync',
        );
      }
    });
  });
}
