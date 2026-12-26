import 'package:blackholecast/domain/discover_categories.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/discover/discover_labels.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('every category has a name, an icon and a translation in en, es and '
      'ca', () {
    for (final code in ['en', 'es', 'ca']) {
      final l10n = lookupAppLocalizations(Locale(code));
      final names = [
        for (final c in DiscoverRootCategory.values) discoverRootName(l10n, c),
      ];
      expect(names.every((n) => n.trim().isNotEmpty), isTrue, reason: code);
      expect(names.toSet(), hasLength(names.length), reason: code);
    }
    // English reads as the canonical names.
    final en = lookupAppLocalizations(const Locale('en'));
    expect(
      {for (final c in DiscoverRootCategory.values) discoverRootName(en, c)},
      {for (final c in DiscoverRootCategory.values) c.name},
    );
    for (final c in DiscoverRootCategory.values) {
      expect(discoverRootIcon(c), isA<IconData>());
    }
  });
}
