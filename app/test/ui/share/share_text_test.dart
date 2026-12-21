import 'package:blackholecast/domain/share_link.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/share/share_text.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

AppLocalizations l(String code) => lookupAppLocalizations(Locale(code));
final link = Uri.parse('https://share.blackholecast.com/k3m9x2tqa');

void main() {
  group('episode text', () {
    test('en', () {
      expect(
        shareEpisodeText(
          l('en'),
          episode: 'Pilot',
          podcast: 'Alpha',
          link: link,
        ),
        'I listened to “Pilot” from Alpha on BlackholeCast. Listen here: $link\n'
        'Don’t have the app? https://blackholecast.com/',
      );
    });
    test('es', () {
      expect(
        shareEpisodeText(
          l('es'),
          episode: 'Piloto',
          podcast: 'Alfa',
          link: link,
        ),
        'He escuchado «Piloto» de Alfa en BlackholeCast. Escúchalo aquí: $link\n'
        'Si no tienes la app: https://blackholecast.com/es/',
      );
    });
    test('ca', () {
      expect(
        shareEpisodeText(
          l('ca'),
          episode: 'Pilot',
          podcast: 'Alfa',
          link: link,
        ),
        'He escoltat «Pilot» de Alfa a BlackholeCast. Escolta’l aquí: $link\n'
        'Si no tens l’app: https://blackholecast.com/ca/',
      );
    });
  });

  group('episode at a minute', () {
    final at = shareLinkAt(link, const Duration(minutes: 12, seconds: 30));
    test('es says "desde el 12:30" and the link carries t', () {
      expect(
        shareEpisodeText(
          l('es'),
          episode: 'Piloto',
          podcast: 'Alfa',
          link: at,
          at: const Duration(minutes: 12, seconds: 30),
        ),
        'Escucha «Piloto» de Alfa desde el 12:30 en BlackholeCast: '
        '$link?t=750\n'
        'Si no tienes la app: https://blackholecast.com/es/',
      );
    });
    test('en and ca', () {
      expect(
        shareEpisodeText(
          l('en'),
          episode: 'Pilot',
          podcast: 'Alpha',
          link: at,
          at: const Duration(minutes: 12, seconds: 30),
        ),
        equals(
          'Listen to “Pilot” from Alpha starting at 12:30 on BlackholeCast: '
          '$link?t=750\n'
          'Don’t have the app? https://blackholecast.com/',
        ),
      );
      expect(
        shareEpisodeText(
          l('ca'),
          episode: 'Pilot',
          podcast: 'Alfa',
          link: at,
          at: const Duration(minutes: 12, seconds: 30),
        ),
        equals(
          'Escolta «Pilot» de Alfa des del 12:30 a BlackholeCast: '
          '$link?t=750\n'
          'Si no tens l’app: https://blackholecast.com/ca/',
        ),
      );
    });
  });

  group('time label', () {
    test('m:ss under an hour, h:mm:ss from an hour', () {
      expect(shareTimeLabel(const Duration(seconds: 5)), '0:05');
      expect(shareTimeLabel(const Duration(minutes: 12, seconds: 30)), '12:30');
      expect(
        shareTimeLabel(
          const Duration(minutes: 59, seconds: 59, milliseconds: 999),
        ),
        '59:59',
      );
      expect(
        shareTimeLabel(const Duration(hours: 1, minutes: 5, seconds: 9)),
        '1:05:09',
      );
      expect(shareTimeLabel(const Duration(hours: 10)), '10:00:00');
    });
  });

  group('podcast and radio text', () {
    test('podcast', () {
      expect(
        sharePodcastText(l('en'), podcast: 'Alpha', link: link),
        'I recommend Alpha on BlackholeCast. Listen here: $link\n'
        'Don’t have the app? https://blackholecast.com/',
      );
      expect(
        sharePodcastText(l('es'), podcast: 'Alfa', link: link),
        'Te recomiendo Alfa en BlackholeCast. Escúchalo aquí: $link\n'
        'Si no tienes la app: https://blackholecast.com/es/',
      );
      expect(
        sharePodcastText(l('ca'), podcast: 'Alfa', link: link),
        'Et recomano Alfa a BlackholeCast. Escolta’l aquí: $link\n'
        'Si no tens l’app: https://blackholecast.com/ca/',
      );
    });
    test('radio', () {
      expect(
        shareRadioText(l('en'), station: 'Radio Uno', link: link),
        'I’m listening to Radio Uno on BlackholeCast. Tune in here: $link\n'
        'Don’t have the app? https://blackholecast.com/',
      );
      expect(
        shareRadioText(l('es'), station: 'Radio Uno', link: link),
        'Estoy escuchando Radio Uno en BlackholeCast. Sintoniza aquí: $link\n'
        'Si no tienes la app: https://blackholecast.com/es/',
      );
      expect(
        shareRadioText(l('ca'), station: 'Radio Uno', link: link),
        'Estic escoltant Radio Uno a BlackholeCast. Sintonitza-hi aquí: $link\n'
        'Si no tens l’app: https://blackholecast.com/ca/',
      );
    });
  });
}
