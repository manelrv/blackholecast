import 'dart:io';

import 'package:blackholecast/ui/theme/bhc_shapes.dart';
import 'package:blackholecast/ui/theme/bhc_theme_file.dart';
import 'package:blackholecast/ui/theme/bhc_tokens.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

BhcThemeFile _load(String id) =>
    BhcThemeFile.parse(File('assets/themes/$id.json').readAsStringSync());

void _palette(
  BhcPalette p, {
  required int background,
  required int surface,
  required int raised,
  required int hairline,
  required int text,
  required int muted,
  required int corona,
  required int onCorona,
  required int glow,
}) {
  expect(p.background, Color(background));
  expect(p.surface, Color(surface));
  expect(p.raised, Color(raised));
  expect(p.hairline, Color(hairline));
  expect(p.text, Color(text));
  expect(p.muted, Color(muted));
  expect(p.corona, Color(corona));
  expect(p.onCorona, Color(onCorona));
  expect(p.glow, Color(glow));
}

void main() {
  // Values of design/era-themes/01-terminal-fosforo.html and
  // 04-escritorio-chaflan.html (the artboards the user picked, S9), plus the
  // T11 shape keys.
  group('terminal-fosforo (artboard 01)', () {
    test('loads with no problems and equals the artboard', () {
      final source = File('assets/themes/terminal-fosforo.json')
          .readAsStringSync();
      expect(BhcThemeFile.loadOrStandard(source).problems, isEmpty);
      final t = _load('terminal-fosforo');
      expect(t.id, 'terminal-fosforo');
      expect(t.name, 'Terminal fósforo');
      _palette(
        t.dark.palette,
        background: 0xFF030A05,
        surface: 0xFF07120A,
        raised: 0xFF0C1D11,
        hairline: 0xFF1C3A24,
        text: 0xFFA6F7B9,
        muted: 0xFF5FB574,
        corona: 0xFFFFC24D,
        onCorona: 0xFF140C00,
        glow: 0xFF3CFF78,
      );
      _palette(
        t.light.palette,
        background: 0xFFEEF3EA,
        surface: 0xFFF8FBF5,
        raised: 0xFFE1EADB,
        hairline: 0xFFBFD0B6,
        text: 0xFF0B2412,
        muted: 0xFF3B5A43,
        corona: 0xFF8A5300,
        onCorona: 0xFFFFF9EE,
        glow: 0xFF7BD893,
      );
      expect(t.dark.glowOpacity, 0.22);
      expect(t.light.glowOpacity, 0.15);
      expect(t.dark.effects.playButtonShadow.blur, 18);
      expect(t.dark.effects.coverShadow.opacity, 0.25);
      final s = t.shapes;
      expect([
        s.tile,
        s.row,
        s.card,
        s.mini,
        s.small,
        s.cell,
        s.bar,
        s.pill,
      ], everyElement(0));
      expect(s.corner, BhcCorner.round);
      expect(s.hero, BhcHero.square);
      expect(t.typography.display, 'JetBrainsMono');
      expect(t.typography.body, 'JetBrainsMono');
      expect(t.motion.press, const Duration(milliseconds: 60));
      expect(t.motion.enter, Duration.zero);
      expect(t.motion.satellite, const Duration(milliseconds: 300));
    });
  });

  group('escritorio-chaflan (artboard 04)', () {
    test('loads with no problems and equals the artboard', () {
      final source = File('assets/themes/escritorio-chaflan.json')
          .readAsStringSync();
      expect(BhcThemeFile.loadOrStandard(source).problems, isEmpty);
      final t = _load('escritorio-chaflan');
      expect(t.id, 'escritorio-chaflan');
      expect(t.name, 'Escritorio chaflán');
      _palette(
        t.dark.palette,
        background: 0xFF0E0B1F,
        surface: 0xFF161233,
        raised: 0xFF211B47,
        hairline: 0xFF3B3375,
        text: 0xFFF4F1FF,
        muted: 0xFFB4ABE0,
        corona: 0xFFFFD23F,
        onCorona: 0xFF1A1300,
        glow: 0xFF7B5CFF,
      );
      _palette(
        t.light.palette,
        background: 0xFFF3EFFA,
        surface: 0xFFFFFFFF,
        raised: 0xFFE7E0F7,
        hairline: 0xFFC3B8E6,
        text: 0xFF1A1433,
        muted: 0xFF4F4775,
        corona: 0xFF6A3DD8,
        onCorona: 0xFFFFFFFF,
        glow: 0xFFB9A6FF,
      );
      expect(t.dark.glowOpacity, 0.25);
      expect(t.light.glowOpacity, 0.15);
      expect(t.dark.effects.coverShadow.blur, 48);
      final s = t.shapes;
      expect(
        [s.tile, s.row, s.card, s.mini, s.small, s.cell, s.bar, s.pill],
        [14, 8, 10, 12, 5, 3, 0, 8],
      );
      expect(s.corner, BhcCorner.chamfer);
      expect(s.hero, BhcHero.circle);
      expect(t.typography.display, 'ChakraPetch');
      expect(t.typography.body, isNull);
      expect(t.motion.press, const Duration(milliseconds: 100));
      expect(t.motion.satellite, const Duration(milliseconds: 800));
    });
  });
}
