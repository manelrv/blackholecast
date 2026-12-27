import 'package:blackholecast/domain/discover_categories.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/discover/category_names.dart';
import 'package:blackholecast/ui/discover/discover_labels.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? noRoot(String level) => null;

  test('each subcategory level is translated and joined; case is ignored', () {
    String name(String n, String lang) =>
        localizedCategoryName(n, lang, rootName: noRoot);
    expect(name('Arts-Books', 'es'), 'Arts · Libros');
    expect(name('arts-books', 'ca'), 'arts · Llibres');
    expect(name('Business-Non-Profit', 'es'), 'Business · Sin ánimo de lucro');
    expect(name('Comedy-Stand-Up', 'ca'), 'Comedy · Monòlegs');
  });

  test(
    'English, other languages and unknown names keep the directory name',
    () {
      String name(String n, String lang) =>
          localizedCategoryName(n, lang, rootName: noRoot);
      expect(name('Arts-Books', 'en'), 'Arts · Books');
      expect(name('Arts-Zorp', 'fr'), 'Arts · Zorp');
      expect(name('Zorp', 'es'), 'Zorp');
    },
  );

  group('discoverCategoryName: top levels read as the Discover grid', () {
    test('every top-level category is named like its grid tile', () {
      for (final locale in ['en', 'es', 'ca']) {
        final l10n = lookupAppLocalizations(Locale(locale));
        for (final c in DiscoverRootCategory.values) {
          expect(
            discoverCategoryName(l10n, c.name),
            discoverRootName(l10n, c),
            reason: '$locale ${c.name}',
          );
        }
      }
    });

    test('subcategories are translated next to their top level', () {
      final es = lookupAppLocalizations(const Locale('es'));
      final ca = lookupAppLocalizations(const Locale('ca'));
      expect(discoverCategoryName(es, 'Arts-Books'), 'Artes · Libros');
      expect(discoverCategoryName(ca, 'Arts-Books'), 'Arts · Llibres');
      expect(
        discoverCategoryName(es, 'Business-Non-Profit'),
        'Negocios · Sin ánimo de lucro',
      );
      expect(discoverCategoryName(ca, 'Comedy-Stand-Up'), 'Comèdia · Monòlegs');
      expect(discoverCategoryName(es, 'Kids & Family'), 'Infancia y familia');
    });
  });
}
