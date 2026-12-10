import 'dart:ui';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/widgets/feed_error_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 404 and 410 both map to notFound in FeedFetcher (S9 status mapping).
  const expected = {
    'en': 'This podcast no longer exists on its server.',
    'es': 'Este podcast ya no existe en su servidor.',
    'ca': 'Aquest podcast ja no existeix al seu servidor.',
  };
  expected.forEach((code, text) {
    test('notFound says the podcast no longer exists ($code, S1)', () {
      final l10n = lookupAppLocalizations(Locale(code));
      expect(feedErrorMessage(l10n, FeedFetchErrorKind.notFound), text);
    });
  });
}
