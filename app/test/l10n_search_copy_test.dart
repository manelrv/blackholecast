import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

AppLocalizations _l(String code) => lookupAppLocalizations(Locale(code));

void main() {
  test('the search field hint mentions stations (S4.1.1)', () {
    expect(_l('en').searchFieldHint, 'Podcasts, stations, or paste a feed URL');
    expect(
      _l('es').searchFieldHint,
      'Podcasts, emisoras o pega la URL de un feed',
    );
    expect(
      _l('ca').searchFieldHint,
      "Pòdcasts, emissores o enganxa l'URL d'un feed",
    );
  });

  test('the search hint mentions stations (S4.1.1)', () {
    expect(
      _l('en').searchHint,
      'Type a podcast or station name, or paste a feed URL.',
    );
    expect(
      _l('es').searchHint,
      'Escribe el nombre de un podcast o de una emisora, o pega la URL de un feed.',
    );
    expect(
      _l('ca').searchHint,
      "Escriu el nom d'un pòdcast o d'una emissora, o enganxa la URL d'un feed.",
    );
  });

  test('homeEmptyLibraryHint and searchHelpPrivate are unchanged', () {
    expect(
      _l('en').homeEmptyLibraryHint,
      'Search a podcast or paste a feed URL in the Search tab.',
    );
    expect(
      _l('en').searchHelpPrivate,
      'Private feeds ask for a username and password.',
    );
  });
}
