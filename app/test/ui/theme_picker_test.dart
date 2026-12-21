import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/theme/bhc_bundled_themes.dart';
import 'package:blackholecast/ui/theme/bhc_shapes.dart';
import 'package:blackholecast/ui/theme/bhc_typography.dart';
import 'package:blackholecast/ui/theme/bhc_theme_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_theme_choice_repository.dart';
import '../support/pump_app.dart';

/// The bundled theme files, read from disk (rootBundle never completes under
/// the widget tester's fake clock).
List<BhcThemeFile> _shipped() => [
  for (final asset in bhcBundledThemeAssets)
    BhcThemeFile.parse(File(asset).readAsStringSync()),
];

/// The standard theme with another id and chamfered corners.
BhcThemeFile _chamfered() {
  final json = jsonDecode(
    File('assets/themes/standard.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  json['id'] = 'cut';
  json['name'] = 'Cut';
  json['shapes']['corner'] = 'chamfer';
  return BhcThemeFile.parse(jsonEncode(json));
}

Future<FakeThemeChoiceRepository> open(
  WidgetTester tester, {
  String locale = 'en',
  String initial = 'standard',
  List<BhcThemeFile>? themes,
}) async {
  final choice = FakeThemeChoiceRepository(initial);
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    overrides: [
      themeChoiceRepositoryProvider.overrideWithValue(choice),
      bundledThemesProvider.overrideWith(
        (ref) async => themes ?? [BhcThemeFile.standard],
      ),
    ],
  );
  await openSettingsSection(
    tester,
    lookupAppLocalizations(Locale(locale)).settingsTitle,
    SettingsSection.general,
  );
  return choice;
}

BhcShapes appShapes(WidgetTester tester) => tester
    .widget<MaterialApp>(find.byType(MaterialApp))
    .theme!
    .extension<BhcShapes>()!;

void main() {
  testWidgets('Theme sits under System, Dark, Light, standard selected', (
    tester,
  ) async {
    await open(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.settingsTheme), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('theme-standard')),
        matching: find.text(l10n.themeNameStandard),
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text(l10n.settingsTheme)).dy,
      greaterThan(tester.getTopLeft(find.text(l10n.appearanceLight)).dy),
    );
    expect(
      tester.getTopLeft(find.text(l10n.settingsTheme)).dy,
      lessThan(
        tester.getTopLeft(find.text(l10n.settingsDefaultEpisodeSort)).dy,
      ),
    );
    final radio = tester.widget<RadioListTile<String>>(
      find.byKey(const ValueKey('theme-standard')),
    );
    expect(radio.value, 'standard');
    expect(
      find.byKey(const ValueKey('theme-standard-swatch')),
      findsNWidgets(3),
    );
  });

  testWidgets('choosing a theme changes the app theme at once and persists', (
    tester,
  ) async {
    final standard = BhcThemeFile.standard;
    final repo = await open(tester, themes: [standard, _chamfered()]);
    expect(appShapes(tester).corner, BhcCorner.round);

    await tester.tap(find.byKey(const ValueKey('theme-cut')));
    await tester.pumpAndSettle();
    expect(repo.id, 'cut');
    expect(appShapes(tester).corner, BhcCorner.chamfer);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.darkTheme!.extension<BhcShapes>()!.corner, BhcCorner.chamfer);

    await tester.tap(find.byKey(const ValueKey('theme-standard')));
    await tester.pumpAndSettle();
    expect(repo.id, 'standard');
    expect(appShapes(tester).corner, BhcCorner.round);
  });

  testWidgets('a stored id is applied at start; an unknown one is standard', (
    tester,
  ) async {
    await open(tester, initial: 'cut', themes: [_chamfered()]);
    expect(appShapes(tester).corner, BhcCorner.chamfer);
  });

  testWidgets('an unknown stored id applies the standard theme', (
    tester,
  ) async {
    await open(tester, initial: 'gone', themes: [_chamfered()]);
    expect(appShapes(tester).corner, BhcCorner.round);
  });

  for (final (locale, names) in [
    ('en', ['Standard', 'Phosphor terminal', 'Cut corners']),
    ('es', ['Estándar', 'Terminal fósforo', 'Esquinas cortadas']),
    ('ca', ['Estàndard', 'Terminal de fòsfor', 'Cantonades tallades']),
  ]) {
    testWidgets('the three shipped themes in order, in $locale', (
      tester,
    ) async {
      await open(tester, locale: locale, themes: _shipped());
      const ids = ['standard', 'terminal-fosforo', 'escritorio-chaflan'];
      final rows = find.byType(RadioListTile<String>).evaluate().toList();
      expect(rows.map((e) => (e.widget as RadioListTile<String>).value), ids);
      for (var i = 0; i < ids.length; i++) {
        final row = find.byKey(ValueKey('theme-${ids[i]}'));
        await tester.ensureVisible(row);
        expect(
          find.descendant(of: row, matching: find.text(names[i])),
          findsOneWidget,
        );
      }
    });
  }

  testWidgets('selecting each shipped theme applies its ThemeData', (
    tester,
  ) async {
    final repo = await open(tester, themes: _shipped());
    ThemeData app() =>
        tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!;
    for (final (id, corner, hero, display) in [
      ('terminal-fosforo', BhcCorner.round, BhcHero.square, 'JetBrainsMono'),
      ('escritorio-chaflan', BhcCorner.chamfer, BhcHero.circle, 'ChakraPetch'),
      ('standard', BhcCorner.round, BhcHero.circle, 'SpaceGrotesk'),
    ]) {
      final row = find.byKey(ValueKey('theme-$id'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(repo.id, id);
      expect(app().extension<BhcShapes>()!.corner, corner, reason: id);
      expect(app().extension<BhcShapes>()!.hero, hero, reason: id);
      expect(app().extension<BhcTypography>()!.display, display, reason: id);
    }
  });

  for (final (locale, label, name) in [
    ('en', 'Theme', 'Standard'),
    ('es', 'Tema', 'Estándar'),
    ('ca', 'Tema', 'Estàndard'),
  ]) {
    testWidgets('labels in $locale', (tester) async {
      await open(tester, locale: locale);
      expect(find.text(label), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('theme-standard')),
          matching: find.text(name),
        ),
        findsOneWidget,
      );
    });
  }
}
