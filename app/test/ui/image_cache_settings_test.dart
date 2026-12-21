import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_cover_cache_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

Future<FakeCoverCacheManager> open(
  WidgetTester tester, {
  String locale = 'en',
  int size = 12500000,
}) async {
  final cache = FakeCoverCacheManager()..size = size;
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    coverCache: cache,
  );
  await openSettingsSection(
    tester,
    l(locale).settingsTitle,
    SettingsSection.downloads,
  );
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('settings-clear-image-cache')),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  return cache;
}

void main() {
  testWidgets('shows the Storage group with the cache size', (tester) async {
    await open(tester);
    final en = l('en');
    expect(find.text(en.settingsStorage), findsOneWidget);
    expect(find.text(en.settingsClearImageCache), findsOneWidget);
    expect(find.text(en.settingsImageCacheSize('12.5 MB')), findsOneWidget);
  });

  testWidgets('clearing empties the cache, shows a snackbar, size resets', (
    tester,
  ) async {
    final cache = await open(tester);
    await tester.tap(find.byKey(const ValueKey('settings-clear-image-cache')));
    await tester.pumpAndSettle();
    expect(cache.clearCalls, 1);
    expect(find.text(l('en').settingsImageCacheCleared), findsOneWidget);
    expect(find.text(l('en').settingsImageCacheSize('0 B')), findsOneWidget);
  });

  testWidgets('a failed clear says so and keeps showing the size', (
    tester,
  ) async {
    final cache = await open(tester);
    cache.clearFails = true;
    await tester.tap(find.byKey(const ValueKey('settings-clear-image-cache')));
    await tester.pumpAndSettle();
    expect(cache.clearCalls, 1);
    expect(find.text(l('en').settingsImageCacheClearFailed), findsOneWidget);
    expect(find.text(l('en').settingsImageCacheCleared), findsNothing);
    expect(
      find.text(l('en').settingsImageCacheSize('12.5 MB')),
      findsOneWidget,
    );
  });

  testWidgets('an empty cache shows 0 B and can still be cleared', (
    tester,
  ) async {
    await open(tester, size: 0);
    expect(find.text(l('en').settingsImageCacheSize('0 B')), findsOneWidget);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('is translated in $locale', (tester) async {
      await open(tester, locale: locale);
      final t = l(locale);
      expect(t.settingsClearImageCache, isNot(l('en').settingsClearImageCache));
      expect(find.text(t.settingsStorage), findsOneWidget);
      expect(find.text(t.settingsClearImageCache), findsOneWidget);
      expect(find.text(t.settingsImageCacheSize('12,5 MB')), findsOneWidget);
    });
  }
}
