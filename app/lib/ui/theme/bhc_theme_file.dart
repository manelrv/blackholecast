import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'bhc_colors.dart';
import 'bhc_effects.dart';
import 'bhc_shapes.dart';
import 'bhc_tokens.dart';
import 'bhc_typography.dart';

/// What a theme sets for one brightness: the palette, the glow strength and
/// the effects.
@immutable
class BhcThemeVariant {
  const BhcThemeVariant({
    required this.palette,
    required this.glowOpacity,
    required this.effects,
  });

  final BhcPalette palette;

  /// Strength of the glow behind artwork (0..1), `BhcColors.glowOpacity`.
  final double glowOpacity;
  final BhcEffects effects;
}

/// The result of [BhcThemeFile.loadOrStandard]: the theme to use and the
/// problems that made the loader fall back to the standard theme (empty when
/// the file was valid).
@immutable
class BhcThemeLoad {
  const BhcThemeLoad(this.theme, this.problems);

  final BhcThemeFile theme;
  final List<String> problems;
}

/// A theme file was rejected; [problems] lists every reason, one per entry,
/// as `<path>: <reason>`.
class BhcThemeFileException implements Exception {
  const BhcThemeFileException(this.problems);

  final List<String> problems;

  @override
  String toString() => 'BhcThemeFileException: ${problems.join('; ')}';
}

/// A theme as a declarative file with no code (D41, format version 1): a
/// palette per brightness, shapes, font families, effects and motion. The
/// format is documented in `docs/architecture.md` (Visual design);
/// `app/assets/themes/standard.json` is the standard theme as a file.
///
/// The loader is strict: every key is required, unknown keys, wrong types and
/// out-of-range values are rejected, font families must be bundled with the
/// app, and text and accent colours must pass a contrast check (WCAG 2 AA). A
/// rejected file never applies in part: [loadOrStandard] falls back to
/// [standard].
@immutable
class BhcThemeFile {
  const BhcThemeFile({
    required this.id,
    required this.name,
    required this.dark,
    required this.light,
    required this.shapes,
    required this.typography,
    required this.motion,
  });

  /// The built-in theme, today's look; the fallback of the loader.
  static const standard = BhcThemeFile(
    id: 'standard',
    name: 'Event edition',
    dark: BhcThemeVariant(
      palette: BhcTokens.dark,
      glowOpacity: BhcTokens.glowOpacityDark,
      effects: BhcEffects.standard,
    ),
    light: BhcThemeVariant(
      palette: BhcTokens.light,
      glowOpacity: BhcTokens.glowOpacityLight,
      effects: BhcEffects.light,
    ),
    shapes: BhcShapes.standard,
    typography: BhcTypography.standard,
    motion: BhcMotion.standard,
  );

  /// The format version this loader reads.
  static const int version = 1;

  /// Font families a theme may name: the ones bundled with the app (D41).
  static const List<String> fontFamilies = [
    BhcType.display,
    'JetBrainsMono',
    'ChakraPetch',
  ];

  final String id;
  final String name;
  final BhcThemeVariant dark;
  final BhcThemeVariant light;
  final BhcShapes shapes;
  final BhcTypography typography;
  final BhcMotion motion;

  /// Parses and validates [source]; throws [BhcThemeFileException] with every
  /// problem found.
  static BhcThemeFile parse(String source) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      throw const BhcThemeFileException(['not valid JSON']);
    }
    final r = _Reader();
    final theme = r.theme(json);
    if (theme == null || r.problems.isNotEmpty) {
      throw BhcThemeFileException(List.unmodifiable(r.problems));
    }
    final contrast = [
      ..._contrastProblems('dark.colors', theme.dark.palette),
      ..._contrastProblems('light.colors', theme.light.palette),
    ];
    if (contrast.isNotEmpty) {
      throw BhcThemeFileException(List.unmodifiable(contrast));
    }
    return theme;
  }

  /// The theme in [source], or [standard] with the problems when the file is
  /// rejected.
  static BhcThemeLoad loadOrStandard(String source) {
    try {
      return BhcThemeLoad(parse(source), const []);
    } on BhcThemeFileException catch (e) {
      return BhcThemeLoad(standard, e.problems);
    }
  }
}

/// Colour pairs that must stay readable: foreground, background, minimum
/// contrast ratio. 4.5:1 is WCAG 2 AA for text (1.4.3); 3:1 for the accent,
/// which marks the ring, progress and the primary action (1.4.11).
const List<(String, String, double)> _contrastPairs = [
  ('text', 'background', 4.5),
  ('text', 'surface', 4.5),
  ('text', 'raised', 4.5),
  ('muted', 'background', 4.5),
  ('muted', 'surface', 4.5),
  ('muted', 'raised', 4.5),
  ('onCorona', 'corona', 4.5),
  ('corona', 'background', 3),
  ('corona', 'surface', 3),
];

List<String> _contrastProblems(String path, BhcPalette p) {
  final colours = _contrastColours(p);
  return [
    for (final (fg, bg, minimum) in _contrastPairs)
      if (_contrast(colours[fg]!, colours[bg]!) case final ratio
          when ratio < minimum)
        '$path: $fg on $bg has contrast ${_ratio(ratio)}:1, '
            'needs at least ${minimum.toStringAsFixed(1)}:1',
  ];
}

/// Contrast ratio of two opaque colours (WCAG 2 relative luminance).
double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

/// Truncated to two decimals, so a failing ratio never reads as the minimum.
String _ratio(double ratio) => ((ratio * 100).floor() / 100).toStringAsFixed(2);

const List<String> _colourKeys = [
  'background',
  'surface',
  'raised',
  'hairline',
  'text',
  'muted',
  'corona',
  'onCorona',
  'glow',
];

/// The palette colours [_contrastPairs] names (hairline and glow are
/// decorative and not checked).
Map<String, Color> _contrastColours(BhcPalette p) => {
  'background': p.background,
  'surface': p.surface,
  'raised': p.raised,
  'text': p.text,
  'muted': p.muted,
  'corona': p.corona,
  'onCorona': p.onCorona,
};

const List<String> _shapeStyleKeys = ['corner', 'hero'];

const List<String> _shapeKeys = [
  'tile',
  'row',
  'card',
  'mini',
  'small',
  'cell',
  'bar',
  'pill',
];

const List<String> _motionKeys = [
  'driftMs',
  'pressMs',
  'chapterMs',
  'glowMs',
  'enterMs',
  'fadeMs',
  'scrollMs',
  'satelliteMs',
];

/// Upper limits that keep a theme cheap to draw: `pill` is the radius token
/// of fully round ends, a blur above 128 or a spread above 32 is a halo far
/// larger than any component, and the slowest motion (the satellite drift) is
/// one minute.
const double _maxRadius = BhcRadius.pill;
const double _maxBlur = 128;
const double _maxSpread = 32;
const int _maxDurationMs = 120000;
const int _maxNameLength = 40;

final RegExp _idPattern = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');
final RegExp _colourPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// Reads a decoded theme file, collecting every problem instead of stopping
/// at the first one. A missing key is reported once by [_object]; readers
/// skip it.
final class _Reader {
  final List<String> problems = [];

  BhcThemeFile? theme(Object? json) {
    final m = _object(json, 'theme', const [
      'version',
      'id',
      'name',
      'dark',
      'light',
      'shapes',
      'typography',
      'motion',
    ], root: true);
    if (m == null) return null;
    if (m.containsKey('version') && m['version'] != BhcThemeFile.version) {
      problems.add('version: expected ${BhcThemeFile.version}');
    }
    final id = _id(m);
    final name = _name(m);
    final dark = _variant(m, 'dark');
    final light = _variant(m, 'light');
    final shapes = _shapes(m);
    final typography = _typography(m);
    final motion = _motion(m);
    if (id == null ||
        name == null ||
        dark == null ||
        light == null ||
        shapes == null ||
        typography == null ||
        motion == null) {
      return null;
    }
    return BhcThemeFile(
      id: id,
      name: name,
      dark: dark,
      light: light,
      shapes: shapes,
      typography: typography,
      motion: motion,
    );
  }

  String? _id(Map<String, Object?> m) {
    if (!m.containsKey('id')) return null;
    final v = m['id'];
    if (v is String && v.length <= _maxNameLength && _idPattern.hasMatch(v)) {
      return v;
    }
    problems.add(
      'id: expected lowercase letters, digits and single hyphens, '
      'at most $_maxNameLength characters',
    );
    return null;
  }

  String? _name(Map<String, Object?> m) {
    if (!m.containsKey('name')) return null;
    final v = m['name'];
    if (v is String) {
      final name = v.trim();
      if (name.isNotEmpty && name.length <= _maxNameLength) return name;
    }
    problems.add('name: expected 1 to $_maxNameLength characters');
    return null;
  }

  BhcThemeVariant? _variant(Map<String, Object?> parent, String key) {
    if (!parent.containsKey(key)) return null;
    final m = _object(parent[key], key, const [
      'colors',
      'glowOpacity',
      'effects',
    ]);
    if (m == null) return null;
    final palette = _palette(m, '$key.colors');
    final glowOpacity = _number(m, 'glowOpacity', key, 1);
    final effects = _effects(m, '$key.effects');
    if (palette == null || glowOpacity == null || effects == null) return null;
    return BhcThemeVariant(
      palette: palette,
      glowOpacity: glowOpacity,
      effects: effects,
    );
  }

  BhcPalette? _palette(Map<String, Object?> parent, String path) {
    if (!parent.containsKey('colors')) return null;
    final m = _object(parent['colors'], path, _colourKeys);
    if (m == null) return null;
    final c = <String, Color>{};
    for (final key in _colourKeys) {
      if (!m.containsKey(key)) continue;
      final v = m[key];
      if (v is String && _colourPattern.hasMatch(v)) {
        c[key] = Color(0xFF000000 | int.parse(v.substring(1), radix: 16));
      } else {
        problems.add('$path.$key: expected a colour as #RRGGBB');
      }
    }
    if (c.length != _colourKeys.length) return null;
    return BhcPalette(
      background: c['background']!,
      surface: c['surface']!,
      raised: c['raised']!,
      hairline: c['hairline']!,
      text: c['text']!,
      muted: c['muted']!,
      corona: c['corona']!,
      onCorona: c['onCorona']!,
      glow: c['glow']!,
    );
  }

  BhcEffects? _effects(Map<String, Object?> parent, String path) {
    if (!parent.containsKey('effects')) return null;
    final m = _object(parent['effects'], path, const [
      'playButtonShadow',
      'coverShadow',
      'glowFalloff',
      'topGlowOpacity',
      'welcomeGlowOpacity',
    ]);
    if (m == null) return null;
    final playButton = _shadow(m, 'playButtonShadow', path);
    final cover = _shadow(m, 'coverShadow', path);
    final falloff = _number(m, 'glowFalloff', path, 1);
    final top = _number(m, 'topGlowOpacity', path, 1);
    final welcome = _number(m, 'welcomeGlowOpacity', path, 1);
    if (playButton == null ||
        cover == null ||
        falloff == null ||
        top == null ||
        welcome == null) {
      return null;
    }
    return BhcEffects(
      playButtonShadow: playButton,
      coverShadow: cover,
      glowFalloff: falloff,
      topGlowOpacity: top,
      welcomeGlowOpacity: welcome,
    );
  }

  BhcShadow? _shadow(Map<String, Object?> parent, String key, String path) {
    if (!parent.containsKey(key)) return null;
    final p = '$path.$key';
    final m = _object(parent[key], p, const ['opacity', 'blur', 'spread']);
    if (m == null) return null;
    final opacity = _number(m, 'opacity', p, 1);
    final blur = _number(m, 'blur', p, _maxBlur);
    final spread = _number(m, 'spread', p, _maxSpread);
    if (opacity == null || blur == null || spread == null) return null;
    return BhcShadow(opacity: opacity, blur: blur, spread: spread);
  }

  BhcShapes? _shapes(Map<String, Object?> parent) {
    if (!parent.containsKey('shapes')) return null;
    final m = _object(parent['shapes'], 'shapes', [
      ..._shapeKeys,
      ..._shapeStyleKeys,
    ]);
    if (m == null) return null;
    final r = {
      for (final key in _shapeKeys) key: _number(m, key, 'shapes', _maxRadius),
    };
    final corner = _choice(m, 'corner', 'shapes', BhcCorner.values);
    final hero = _choice(m, 'hero', 'shapes', BhcHero.values);
    if (r.values.any((v) => v == null) || corner == null || hero == null) {
      return null;
    }
    return BhcShapes(
      corner: corner,
      hero: hero,
      tile: r['tile']!,
      row: r['row']!,
      card: r['card']!,
      mini: r['mini']!,
      small: r['small']!,
      cell: r['cell']!,
      bar: r['bar']!,
      pill: r['pill']!,
    );
  }

  BhcTypography? _typography(Map<String, Object?> parent) {
    if (!parent.containsKey('typography')) return null;
    final m = _object(parent['typography'], 'typography', const [
      'display',
      'body',
    ]);
    if (m == null) return null;
    String? display;
    var valid = m.containsKey('display') && m.containsKey('body');
    if (m.containsKey('display')) {
      final v = m['display'];
      if (v is String && BhcThemeFile.fontFamilies.contains(v)) {
        display = v;
      } else {
        valid = false;
        problems.add(
          v is String
              ? 'typography.display: unknown font family "$v"; '
                    'bundled: ${BhcThemeFile.fontFamilies.join(', ')}'
              : 'typography.display: expected a bundled font family',
        );
      }
    }
    final body = m['body'];
    if (m.containsKey('body') &&
        body != null &&
        !(body is String && BhcThemeFile.fontFamilies.contains(body))) {
      valid = false;
      problems.add(
        body is String
            ? 'typography.body: unknown font family "$body"; '
                  'bundled: ${BhcThemeFile.fontFamilies.join(', ')}'
            : 'typography.body: expected null or a bundled font family',
      );
    }
    if (!valid) return null;
    return BhcTypography(display: display!, body: body as String?);
  }

  BhcMotion? _motion(Map<String, Object?> parent) {
    if (!parent.containsKey('motion')) return null;
    final m = _object(parent['motion'], 'motion', _motionKeys);
    if (m == null) return null;
    final d = <String, Duration>{};
    for (final key in _motionKeys) {
      if (!m.containsKey(key)) continue;
      final v = m[key];
      if (v is int && v >= 0 && v <= _maxDurationMs) {
        d[key] = Duration(milliseconds: v);
      } else {
        problems.add(
          'motion.$key: expected a whole number from 0 to $_maxDurationMs',
        );
      }
    }
    if (d.length != _motionKeys.length) return null;
    // Curves are not part of the format: they keep the standard values.
    return BhcMotion(
      drift: d['driftMs']!,
      press: d['pressMs']!,
      chapter: d['chapterMs']!,
      glow: d['glowMs']!,
      enter: d['enterMs']!,
      fade: d['fadeMs']!,
      scroll: d['scrollMs']!,
      satellite: d['satelliteMs']!,
    );
  }

  /// [value] as an object with exactly [keys]; reports unknown and missing
  /// keys.
  Map<String, Object?>? _object(
    Object? value,
    String path,
    List<String> keys, {
    bool root = false,
  }) {
    if (value is! Map<String, Object?>) {
      problems.add('$path: expected an object');
      return null;
    }
    String at(String key) => root ? key : '$path.$key';
    for (final key in value.keys) {
      if (!keys.contains(key)) problems.add('${at(key)}: unknown key');
    }
    for (final key in keys) {
      if (!value.containsKey(key)) problems.add('${at(key)}: missing');
    }
    return value;
  }

  /// The value of [values] named by the string at [key]; null (and a problem)
  /// otherwise, or null alone when the key is missing.
  T? _choice<T extends Enum>(
    Map<String, Object?> m,
    String key,
    String path,
    List<T> values,
  ) {
    if (!m.containsKey(key)) return null;
    final v = m[key];
    for (final value in values) {
      if (v == value.name) return value;
    }
    final names = values.map((e) => '"${e.name}"');
    problems.add(
      '$path.$key: expected ${names.take(names.length - 1).join(', ')} '
      'or ${names.last}',
    );
    return null;
  }

  /// A number from 0 to [max]; null (and a problem) otherwise, or null alone
  /// when the key is missing.
  double? _number(Map<String, Object?> m, String key, String path, num max) {
    if (!m.containsKey(key)) return null;
    final v = m[key];
    if (v is num && v >= 0 && v <= max) return v.toDouble();
    problems.add('$path.$key: expected a number from 0 to ${_fmt(max)}');
    return null;
  }

  static String _fmt(num n) =>
      n == n.roundToDouble() ? n.toInt().toString() : n.toString();
}
