import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/theme/bhc_shapes.dart';
import 'package:blackholecast/ui/theme/bhc_theme_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_theme_choice_repository.dart';
import '../support/pump_app.dart';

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
  await openYouEntry(
    tester,
    lookupAppLocalizations(Locale(locale)).settingsTitle,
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
      lessThan(tester.getTopLeft(find.text(l10n.settingsPlayback)).dy),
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
