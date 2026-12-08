import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guard for the theme refactor: style primitives (corner radii, shapes,
/// shadows, colours, motion) live in `lib/ui/theme/`, and components read
/// them from the theme extensions. A new literal outside that folder fails
/// here with its file:line and pattern. Font sizes and EdgeInsets are not
/// checked: they stay component values (see odd/tasks/community-themes.md
/// L7 and L8).
final _patterns = <String, RegExp>{
  'Radius.circular(<number>': RegExp(r'Radius\.circular\(\s*\d'),
  'StadiumBorder': RegExp(r'StadiumBorder'),
  'BhcRadius.': RegExp(r'BhcRadius\.'),
  'BhcType.display': RegExp(r'BhcType\.display'),
  'BoxShadow(': RegExp(r'BoxShadow\('),
  'Color(0x': RegExp(r'Color\(0x'),
  'Colors.': RegExp(r'(?<![A-Za-z])Colors\.(?!transparent\b)'),
  'Duration(milliseconds: <number>': RegExp(r'Duration\(milliseconds:\s*\d'),
};

/// Literals that must stay outside the theme: path (under lib/ui/), pattern,
/// how many occurrences, and why. A new occurrence beyond the count fails.
const _allowlist = <({String path, String pattern, int count, String why})>[
  (
    path: 'player/player_scrubber.dart',
    pattern: 'Radius.circular(<number>',
    count: 1,
    why: 'one-pixel rounding of the chapter tick painted on a canvas',
  ),
  (
    path: 'shell/desktop_header.dart',
    pattern: 'Color(0x',
    count: 1,
    why: "Windows' own close-button red, the system look, not the theme",
  ),
  (
    path: 'shell/desktop_header.dart',
    pattern: 'Colors.',
    count: 1,
    why: 'white glyph on the Windows close-button red',
  ),
  (
    path: 'player/mini_player.dart',
    pattern: 'Duration(milliseconds: <number>',
    count: 1,
    why: 'delay before the buffering spinner shows, not visual motion',
  ),
  (
    path: 'search/unified_search_controller.dart',
    pattern: 'Duration(milliseconds: <number>',
    count: 1,
    why: 'search debounce, not visual motion',
  ),
];

/// "path:line: pattern" for every style literal in [sources] (path under
/// lib/ui/ -> file text) that the [allowlist] does not cover.
List<String> findStyleLiterals(
  Map<String, String> sources, {
  List<({String path, String pattern, int count, String why})> allowlist =
      _allowlist,
}) {
  final found = <String>[];
  final seen = <String, int>{};
  for (final MapEntry(key: path, value: text) in sources.entries) {
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trimLeft().startsWith('//')) continue;
      for (final MapEntry(key: name, value: regex) in _patterns.entries) {
        for (final _ in regex.allMatches(lines[i])) {
          final key = '$path|$name';
          final used = seen[key] = (seen[key] ?? 0) + 1;
          final allowed = allowlist
              .where((a) => a.path == path && a.pattern == name)
              .fold(0, (sum, a) => sum + a.count);
          if (used > allowed) found.add('lib/ui/$path:${i + 1}: $name');
        }
      }
    }
  }
  return found;
}

void main() {
  test('no style literal outside lib/ui/theme/ except the allowlist', () {
    final root = Directory('lib/ui');
    final sources = <String, String>{};
    for (final file in root.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final path = file.path.substring('lib/ui/'.length);
      if (path.startsWith('theme/')) continue;
      sources[path] = file.readAsStringSync();
    }
    expect(sources, isNotEmpty);
    expect(
      findStyleLiterals(sources),
      isEmpty,
      reason:
          'Style literals belong in the theme (lib/ui/theme/), read through '
          'BhcShapes, BhcTypography, BhcEffects, BhcMotion or BhcColors. If '
          'this one must stay, add it to the allowlist with its reason.',
    );
  });

  test('every allowlist entry still matches a literal', () {
    for (final a in _allowlist) {
      final text = File('lib/ui/${a.path}').readAsStringSync();
      final regex = _patterns[a.pattern]!;
      final hits = text
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .fold(0, (n, l) => n + regex.allMatches(l).length);
      expect(hits, greaterThanOrEqualTo(a.count), reason: '${a.path} ${a.why}');
    }
  });

  group('the scanner', () {
    const samples = {
      'Radius.circular(<number>': 'final r = BorderRadius.circular(12.5);',
      'StadiumBorder': 'shape: const StadiumBorder(),',
      'BhcRadius.': 'final r = BhcRadius.card;',
      'BhcType.display': 'fontFamily: BhcType.display,',
      'BoxShadow(': 'boxShadow: [BoxShadow(blurRadius: 4)],',
      'Color(0x': 'color: const Color(0xFF000000),',
      'Colors.': 'color: Colors.white,',
      'Duration(milliseconds: <number>': 'd: const Duration(milliseconds: 90),',
    };

    for (final MapEntry(key: name, value: line) in samples.entries) {
      test('flags $name with file:line', () {
        final found = findStyleLiterals({
          'home/x.dart': 'import "a";\n$line\n',
        }, allowlist: const []);
        expect(found, ['lib/ui/home/x.dart:2: $name']);
      });
    }

    test('accepts the theme reads, Colors.transparent and comments', () {
      final found = findStyleLiterals({
        'home/x.dart': [
          'final r = BorderRadius.circular(shapes.card);',
          'color: Colors.transparent,',
          'color: BhcColors.of(context).muted,',
          'seek: Duration(milliseconds: v.round()),',
          '/// BoxShadow( and Color(0x in a doc comment',
        ].join('\n'),
      }, allowlist: const []);
      expect(found, isEmpty);
    });

    test('an allowlist entry covers its count and no more', () {
      const entry = (
        path: 'home/x.dart',
        pattern: 'Color(0x',
        count: 1,
        why: 'test',
      );
      final found = findStyleLiterals(
        {'home/x.dart': 'a: Color(0x1),\nb: Color(0x2),'},
        allowlist: const [entry],
      );
      expect(found, ['lib/ui/home/x.dart:2: Color(0x']);
    });
  });
}
