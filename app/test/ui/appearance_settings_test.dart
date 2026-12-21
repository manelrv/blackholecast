import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;
import 'package:blackholecast/domain/appearance_mode.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_appearance_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

Future<FakeAppearanceRepository> open(
  WidgetTester tester, {
  String locale = 'en',
  AppearanceMode initial = AppearanceMode.system,
}) async {
  final appearance = FakeAppearanceRepository(initial);
  await pumpApp(
    tester,
    FakePodcastRepository(),
    appearance: appearance,
    locale: locale,
  );
  await openSettingsSection(
    tester,
    lookupAppLocalizations(Locale(locale)).settingsTitle,
    SettingsSection.general,
  );
  return appearance;
}

ThemeMode themeMode(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode!;

Set<AppearanceMode> selected(WidgetTester tester) => tester
    .widget<SegmentedButton<AppearanceMode>>(
      find.byType(SegmentedButton<AppearanceMode>),
    )
    .selected;

void main() {
  testWidgets('Appearance section near the top, System selected', (
    tester,
  ) async {
    await open(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.settingsAppearance), findsOneWidget);
    expect(selected(tester), {AppearanceMode.system});
    expect(themeMode(tester), ThemeMode.system);
    // Above the default episode order, in the General section.
    expect(
      tester.getTopLeft(find.text(l10n.settingsAppearance)).dy,
      lessThan(
        tester.getTopLeft(find.text(l10n.settingsDefaultEpisodeSort)).dy,
      ),
    );
  });

  testWidgets('choosing Dark then Light applies and persists at once', (
    tester,
  ) async {
    final repo = await open(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));

    await tester.tap(find.text(l10n.appearanceDark));
    await tester.pumpAndSettle();
    expect(repo.mode, AppearanceMode.dark);
    expect(themeMode(tester), ThemeMode.dark);
    expect(selected(tester), {AppearanceMode.dark});
    expect(
      Theme.of(tester.element(find.byType(SegmentedButton<AppearanceMode>)))
          .brightness,
      Brightness.dark,
    );

    await tester.tap(find.text(l10n.appearanceLight));
    await tester.pumpAndSettle();
    expect(repo.mode, AppearanceMode.light);
    expect(themeMode(tester), ThemeMode.light);
    expect(
      Theme.of(tester.element(find.byType(SegmentedButton<AppearanceMode>)))
          .brightness,
      Brightness.light,
    );
  });

  testWidgets('a stored mode is applied at start', (tester) async {
    await open(tester, initial: AppearanceMode.light);
    expect(themeMode(tester), ThemeMode.light);
    expect(selected(tester), {AppearanceMode.light});
  });

  for (final (locale, title, system, dark, light) in [
    ('en', 'Appearance', 'System', 'Dark', 'Light'),
    ('es', 'Apariencia', 'Sistema', 'Oscuro', 'Claro'),
    ('ca', 'Aparença', 'Sistema', 'Fosc', 'Clar'),
  ]) {
    testWidgets('labels in $locale', (tester) async {
      await open(tester, locale: locale);
      for (final text in [title, system, dark, light]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });
  }
}
