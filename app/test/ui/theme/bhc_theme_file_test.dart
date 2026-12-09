import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:blackholecast/ui/theme/bhc_effects.dart';
import 'package:blackholecast/ui/theme/bhc_shapes.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/theme/bhc_theme_file.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:blackholecast/ui/theme/bhc_typography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _standardPath = 'assets/themes/standard.json';

String _standardSource() => File(_standardPath).readAsStringSync();

/// The standard theme file as JSON, edited by [edit] and encoded again.
String _edited(void Function(Map<String, dynamic> json) edit) {
  final json = jsonDecode(_standardSource()) as Map<String, dynamic>;
  edit(json);
  return jsonEncode(json);
}

void _expectSamePalette(BhcPalette actual, BhcPalette expected) {
  expect(actual.background, expected.background);
  expect(actual.surface, expected.surface);
  expect(actual.raised, expected.raised);
  expect(actual.hairline, expected.hairline);
  expect(actual.text, expected.text);
  expect(actual.muted, expected.muted);
  expect(actual.corona, expected.corona);
  expect(actual.onCorona, expected.onCorona);
  expect(actual.glow, expected.glow);
}

void _expectSameVariant(BhcThemeVariant actual, BhcThemeVariant expected) {
  _expectSamePalette(actual.palette, expected.palette);
  expect(actual.glowOpacity, expected.glowOpacity);
  expect(actual.effects, expected.effects);
}

void _expectSameTheme(BhcThemeFile actual, BhcThemeFile expected) {
  expect(actual.id, expected.id);
  expect(actual.name, expected.name);
  _expectSameVariant(actual.dark, expected.dark);
  _expectSameVariant(actual.light, expected.light);
  final s = actual.shapes, e = expected.shapes;
  expect(
    [s.tile, s.row, s.card, s.mini, s.small, s.cell, s.bar, s.pill],
    [e.tile, e.row, e.card, e.mini, e.small, e.cell, e.bar, e.pill],
  );
  expect(s.corner, e.corner);
  expect(s.hero, e.hero);
  expect(actual.typography.display, expected.typography.display);
  expect(actual.typography.body, expected.typography.body);
  final m = actual.motion, n = expected.motion;
  expect(
    [m.drift, m.press, m.chapter, m.glow, m.enter, m.fade, m.scroll],
    [n.drift, n.press, n.chapter, n.glow, n.enter, n.fade, n.scroll],
  );
  expect(m.satellite, n.satellite);
  expect(m.pressCurve, n.pressCurve);
  expect(m.glowCurve, n.glowCurve);
  expect(m.enterCurve, n.enterCurve);
}

/// The problems [source] is rejected with (the standard theme is returned).
List<String> _problems(String source) {
  final load = BhcThemeFile.loadOrStandard(source);
  expect(load.theme, same(BhcThemeFile.standard));
  expect(load.problems, isNotEmpty);
  return load.problems;
}

void main() {
  group('standard theme', () {
    test('the bundled file loads without problems', () {
      final load = BhcThemeFile.loadOrStandard(_standardSource());
      expect(load.problems, isEmpty);
    });

    test('the bundled file equals the built-in theme (today\'s look)', () {
      _expectSameTheme(
        BhcThemeFile.parse(_standardSource()),
        BhcThemeFile.standard,
      );
    });

    test('the built-in theme holds the current tokens and extensions', () {
      const t = BhcThemeFile.standard;
      _expectSamePalette(t.dark.palette, BhcTokens.dark);
      _expectSamePalette(t.light.palette, BhcTokens.light);
      expect(t.dark.glowOpacity, BhcTokens.glowOpacityDark);
      expect(t.light.glowOpacity, BhcTokens.glowOpacityLight);
      expect(t.dark.effects, BhcEffects.standard);
      expect(t.light.effects, BhcEffects.light);
      expect(t.shapes, same(BhcShapes.standard));
      expect(t.typography, same(BhcTypography.standard));
      expect(t.motion, same(BhcMotion.standard));
    });

    test('a theme built from the file matches BhcTheme.dark and light', () {
      final file = BhcThemeFile.parse(_standardSource());
      for (final (brightness, expected) in [
        (Brightness.dark, BhcTheme.dark()),
        (Brightness.light, BhcTheme.light()),
      ]) {
        final actual = BhcTheme.fromFile(file, brightness);
        expect(actual.brightness, brightness);
        expect(actual.colorScheme, expected.colorScheme);
        expect(actual.textTheme, expected.textTheme);
        final c = actual.extension<BhcColors>()!;
        final d = expected.extension<BhcColors>()!;
        expect(
          [c.glow, c.ring, c.ringTrack, c.hairline, c.text, c.muted, c.raised],
          [d.glow, d.ring, d.ringTrack, d.hairline, d.text, d.muted, d.raised],
        );
        expect(c.glowOpacity, d.glowOpacity);
        expect(c.onRing, d.onRing);
        expect(
          actual.extension<BhcEffects>(),
          expected.extension<BhcEffects>(),
        );
      }
    });

    test('the shape styles of the file are round and circle', () {
      final shapes = BhcThemeFile.parse(_standardSource()).shapes;
      expect(shapes.corner, BhcCorner.round);
      expect(shapes.hero, BhcHero.circle);
    });

    test('a theme file can switch the corner style and the hero shape', () {
      final file = BhcThemeFile.parse(
        _edited((j) {
          j['shapes']['corner'] = 'chamfer';
          j['shapes']['hero'] = 'square';
        }),
      );
      expect(file.shapes.corner, BhcCorner.chamfer);
      expect(file.shapes.hero, BhcHero.square);
      final theme = BhcTheme.fromFile(file, Brightness.dark);
      expect(theme.extension<BhcShapes>()!.corner, BhcCorner.chamfer);
      expect(theme.extension<BhcShapes>()!.hero, BhcHero.square);
    });

    test('a theme file can change palette, shapes and type', () {
      final file = BhcThemeFile.parse(
        _edited((j) {
          j['id'] = 'paper';
          j['name'] = 'Paper';
          j['shapes']['card'] = 0;
          (j['dark']['colors'] as Map)['corona'] = '#FFFFFF';
          j['typography']['body'] = 'SpaceGrotesk';
          j['motion']['enterMs'] = 0;
        }),
      );
      expect(file.id, 'paper');
      expect(file.name, 'Paper');
      final theme = BhcTheme.fromFile(file, Brightness.dark);
      expect(theme.colorScheme.primary, const Color(0xFFFFFFFF));
      expect(theme.extension<BhcShapes>()!.card, 0);
      expect(theme.extension<BhcTypography>()!.body, 'SpaceGrotesk');
      expect(theme.textTheme.bodyMedium!.fontFamily, 'SpaceGrotesk');
      expect(theme.extension<BhcMotion>()!.enter, Duration.zero);
    });
  });

  group('strict loader falls back to the standard theme', () {
    test('invalid JSON', () {
      expect(_problems('{"version": 1,'), ['not valid JSON']);
    });

    test('a top level that is not an object', () {
      expect(_problems('[]'), ['theme: expected an object']);
    });

    test('an unsupported version', () {
      expect(_problems(_edited((j) => j['version'] = 2)), [
        'version: expected 1',
      ]);
    });

    test('an unknown key, at any level', () {
      expect(
        _problems(
          _edited((j) {
            j['extra'] = true;
            j['shapes']['bevel'] = 2;
          }),
        ),
        unorderedEquals(['extra: unknown key', 'shapes.bevel: unknown key']),
      );
    });

    test('a missing key, at any level', () {
      expect(
        _problems(
          _edited((j) {
            j.remove('motion');
            (j['light']['colors'] as Map).remove('muted');
          }),
        ),
        unorderedEquals(['motion: missing', 'light.colors.muted: missing']),
      );
    });

    test('a missing corner or hero', () {
      expect(
        _problems(
          _edited((j) {
            (j['shapes'] as Map).remove('corner');
            (j['shapes'] as Map).remove('hero');
          }),
        ),
        unorderedEquals(['shapes.corner: missing', 'shapes.hero: missing']),
      );
    });

    test('a corner or hero that is not one of the allowed names', () {
      expect(
        _problems(
          _edited((j) {
            j['shapes']['corner'] = 'bevel';
            j['shapes']['hero'] = 3;
          }),
        ),
        unorderedEquals([
          'shapes.corner: expected "round" or "chamfer"',
          'shapes.hero: expected "circle" or "square"',
        ]),
      );
      expect(_problems(_edited((j) => j['shapes']['hero'] = 'Circle')), [
        'shapes.hero: expected "circle" or "square"',
      ]);
    });

    test('a colour that is not opaque #RRGGBB', () {
      expect(
        _problems(
          _edited((j) {
            (j['dark']['colors'] as Map)['hairline'] = '#80FFFFFF';
            (j['dark']['colors'] as Map)['glow'] = 'orange';
          }),
        ),
        unorderedEquals([
          'dark.colors.hairline: expected a colour as #RRGGBB',
          'dark.colors.glow: expected a colour as #RRGGBB',
        ]),
      );
    });

    test('numbers out of range or of the wrong type', () {
      expect(
        _problems(
          _edited((j) {
            j['shapes']['row'] = -1;
            j['shapes']['tile'] = '15';
            j['dark']['glowOpacity'] = 1.5;
            j['dark']['effects']['coverShadow']['blur'] = 500;
            j['motion']['fadeMs'] = 150.5;
            j['motion']['driftMs'] = 120001;
          }),
        ),
        unorderedEquals([
          'shapes.row: expected a number from 0 to 999',
          'shapes.tile: expected a number from 0 to 999',
          'dark.glowOpacity: expected a number from 0 to 1',
          'dark.effects.coverShadow.blur: expected a number from 0 to 128',
          'motion.fadeMs: expected a whole number from 0 to 120000',
          'motion.driftMs: expected a whole number from 0 to 120000',
        ]),
      );
    });

    test('a font family the app does not bundle', () {
      expect(
        _problems(
          _edited((j) {
            j['typography']['display'] = 'Comic Sans MS';
            j['typography']['body'] = 42;
          }),
        ),
        unorderedEquals([
          'typography.display: unknown font family "Comic Sans MS"; '
              'bundled: SpaceGrotesk, JetBrainsMono, ChakraPetch',
          'typography.body: expected null or a bundled font family',
        ]),
      );
    });

    test('the bundled theme fonts are accepted', () {
      for (final family in ['JetBrainsMono', 'ChakraPetch']) {
        final file = BhcThemeFile.parse(
          _edited((j) {
            j['typography']['display'] = family;
            j['typography']['body'] = family;
          }),
        );
        expect(file.typography.display, family);
        expect(file.typography.body, family);
      }
    });

    test('a bad id or name', () {
      expect(
        _problems(
          _edited((j) {
            j['id'] = 'My Theme';
            j['name'] = '  ';
          }),
        ),
        unorderedEquals([
          'id: expected lowercase letters, digits and single hyphens, '
              'at most 40 characters',
          'name: expected 1 to 40 characters',
        ]),
      );
    });
  });

  group('contrast check', () {
    test('rejects text that is unreadable on its background', () {
      final problems = _problems(
        _edited((j) {
          (j['dark']['colors'] as Map)['text'] = '#05060A';
        }),
      );
      expect(problems, [
        'dark.colors: text on background has contrast 1.00:1, '
            'needs at least 4.5:1',
        'dark.colors: text on surface has contrast 1.05:1, '
            'needs at least 4.5:1',
        'dark.colors: text on raised has contrast 1.13:1, '
            'needs at least 4.5:1',
      ]);
    });

    test('checks muted text, content on the accent and the accent', () {
      final problems = _problems(
        _edited((j) {
          final light = j['light']['colors'] as Map;
          light['muted'] = '#B0A898';
          light['onCorona'] = '#A05A10';
          light['corona'] = '#E0C9A0';
        }),
      );
      expect(problems, hasLength(6));
      expect(problems, everyElement(startsWith('light.colors: ')));
      expect(
        problems.map((p) => p.split(' has ').first),
        unorderedEquals([
          'light.colors: muted on background',
          'light.colors: muted on surface',
          'light.colors: muted on raised',
          'light.colors: onCorona on corona',
          'light.colors: corona on background',
          'light.colors: corona on surface',
        ]),
      );
      expect(
        problems.where((p) => p.contains('corona on ')),
        everyElement(endsWith('needs at least 3.0:1')),
      );
    });

    test('a structurally broken file is not contrast-checked', () {
      expect(
        _problems(
          _edited((j) {
            (j['dark']['colors'] as Map)['text'] = '#05060A';
            j['shapes']['card'] = -1;
          }),
        ),
        ['shapes.card: expected a number from 0 to 999'],
      );
    });
  });
}
