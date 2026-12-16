import 'dart:ui' show Locale;

import 'package:blackholecast/data/player/browse_media_items.dart';
import 'package:flutter_test/flutter_test.dart';

/// The car's radio texts in en, es and ca (S6).
void main() {
  test('section and live texts per language', () {
    final en = browseStringsFor(const Locale('en'));
    expect(
      [en.stations, en.podcasts, en.featured, en.live],
      ['Stations', 'Podcasts', 'Featured', 'Live'],
    );
    final es = browseStringsFor(const Locale('es'));
    expect(
      [es.stations, es.podcasts, es.featured, es.live],
      ['Emisoras', 'Podcasts', 'Destacadas', 'En directo'],
    );
    final ca = browseStringsFor(const Locale('ca'));
    expect(
      [ca.stations, ca.podcasts, ca.featured, ca.live],
      ['Emissores', 'Podcasts', 'Destacades', 'En directe'],
    );
  });

  test('the all-stations folder per language', () {
    expect(
      browseStringsFor(const Locale('en')).allStations,
      'All your stations',
    );
    expect(
      browseStringsFor(const Locale('es')).allStations,
      'Todas tus emisoras',
    );
    expect(
      browseStringsFor(const Locale('ca')).allStations,
      'Totes les teves emissores',
    );
  });

  test('a language without translation falls back to English', () {
    expect(browseLanguage(const Locale('fr')), 'en');
    expect(browseLanguage(const Locale('ca', 'ES')), 'ca');
    expect(browseStringsFor(const Locale('fr')).stations, 'Stations');
  });
}
