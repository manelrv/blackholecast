import 'package:blackholecast/ui/radio/country_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every ISO 3166-1 alpha-2 country and XK, nothing else', () {
    final codes = radioCountryCodes;
    expect(codes, hasLength(250));
    expect(codes.toSet(), hasLength(250));
    for (final c in ['ES', 'AD', 'AR', 'MX', 'JP', 'XK', 'AQ', 'AX', 'US']) {
      expect(codes, contains(c));
    }
    for (final c in ['001', '419', 'EU', 'UN', 'QO', 'ZZ', 'EZ', 'AN', 'YU']) {
      expect(codes, isNot(contains(c)));
    }
    expect(codes.every((c) => RegExp(r'^[A-Z]{2}$').hasMatch(c)), isTrue);
    // Every code has a real name in each language, not the code itself.
    for (final c in codes) {
      for (final l in ['en', 'es', 'ca']) {
        expect(radioCountryName(c, l), isNot(c), reason: '$c $l');
      }
    }
  });

  test('names per language; any other language is English', () {
    expect(radioCountryName('ES', 'en'), 'Spain');
    expect(radioCountryName('ES', 'es'), 'España');
    expect(radioCountryName('ES', 'ca'), 'Espanya');
    expect(radioCountryName('DE', 'en'), 'Germany');
    expect(radioCountryName('DE', 'es'), 'Alemania');
    expect(radioCountryName('DE', 'ca'), 'Alemanya');
    expect(radioCountryName('DE', 'fr'), 'Germany');
    expect(radioCountryName('ZZ', 'es'), 'ZZ');
  });

  test('sorted by the name without accents or case', () {
    // es: Albania, Austria, España, Islas Aland.
    final es = sortRadioCountryCodes(['ES', 'AX', 'AT', 'AL'], 'es');
    expect(es, ['AL', 'AT', 'ES', 'AX']);
    // en: "Åland Islands" sorts as "aland", between Afghanistan and Albania.
    final en = sortRadioCountryCodes(['AL', 'AX', 'AF', 'AT'], 'en');
    expect(en, ['AF', 'AX', 'AL', 'AT']);
    // ca: every name has a first letter to sort by.
    final all = sortRadioCountryCodes(radioCountryCodes, 'ca');
    final names = [for (final c in all) radioCountryName(c, 'ca')];
    expect(names.first.startsWith('A'), isTrue);
    expect(all, hasLength(250));
  });
}
