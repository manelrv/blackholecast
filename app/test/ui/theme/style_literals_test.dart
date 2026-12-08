import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guard for the theme refactor: style primitives (corner radii, shapes,
/// shadows, colours, motion) live in `lib/ui/theme/`, and components read
/// them from the theme extensions. A new literal outside that folder fails
/// here with its file:line and pattern. Font sizes and EdgeInsets are not
/// checked: they stay component values (see odd/tasks/community-themes.md
/// L7 and L8).
final _patterns = <String, RegExp>{
  'Radius.circular(<number>': RegExp(r'Radius\s*\.\s*circular\(\s*\d'),
  'StadiumBorder': RegExp(r'StadiumBorder'),
  'BhcRadius.': RegExp(r'BhcRadius\s*\.'),
  'BhcType.display': RegExp(r'BhcType\s*\.\s*display'),
  'BoxShadow(': RegExp(r'BoxShadow\s*\('),
  'Color(0x': RegExp(r'Color\(\s*0x'),
  'Color.fromARGB/fromRGBO': RegExp(r'Color\s*\.\s*from(ARGB|RGBO)\s*\('),
  'Colors.': RegExp(r'(?<![A-Za-z])Colors\s*\.\s*(?!transparent\b)'),
  'fontFamily: <string>': RegExp(
    r'fontFamily\s*:\s*['
    "'"
    r'"]',
  ),
  'BhcMotionTokens.': RegExp(r'BhcMotionTokens\s*\.'),
  'Duration(milliseconds: <number>': RegExp(
    r'Duration\(\s*milliseconds\s*:\s*\d',
  ),
};

/// [source] with comments (line and nested block) and the text inside
/// strings turned into spaces, keeping quotes, newlines and every offset, so
/// a match position still maps to its line.
String blankCommentsAndStrings(String source) {
  final out = StringBuffer();
  var i = 0;
  void blank(int from, int to) {
    for (var k = from; k < to; k++) {
      out.write(source[k] == '\n' ? '\n' : ' ');
    }
  }

  while (i < source.length) {
    final c = source[i];
    if (source.startsWith('//', i)) {
      var end = source.indexOf('\n', i);
      if (end < 0) end = source.length;
      blank(i, end);
      i = end;
    } else if (source.startsWith('/*', i)) {
      var depth = 1;
      var k = i + 2;
      while (k < source.length && depth > 0) {
        if (source.startsWith('/*', k)) {
          depth++;
          k += 2;
        } else if (source.startsWith('*/', k)) {
          depth--;
          k += 2;
        } else {
          k++;
        }
      }
      blank(i, k);
      i = k;
    } else if (c == "'" || c == '"') {
      final raw = i > 0 && source[i - 1] == 'r';
      final triple = source.startsWith(c * 3, i);
      final quote = triple ? c * 3 : c;
      out.write(quote);
      var k = i + quote.length;
      var braces = 0;
      while (k < source.length) {
        if (braces == 0 && source.startsWith(quote, k)) break;
        if (!raw && source[k] == r'\') {
          blank(k, k + 2 > source.length ? source.length : k + 2);
          k += 2;
          continue;
        }
        if (!raw && source.startsWith(r'${', k)) braces++;
        if (braces > 0 && source[k] == '}') braces--;
        if (!triple && braces == 0 && source[k] == '\n') break;
        blank(k, k + 1);
        k++;
      }
      if (k < source.length && source.startsWith(quote, k)) {
        out.write(quote);
        k += quote.length;
      }
      i = k;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

/// Every style literal of [source] as (pattern name, 1-based line of the
/// match start), in file order.
List<(String, int)> styleMatches(String source) {
  final code = blankCommentsAndStrings(source);
  final hits = <(int, String)>[];
  for (final MapEntry(key: name, value: regex) in _patterns.entries) {
    for (final m in regex.allMatches(code)) {
      hits.add((m.start, name));
    }
  }
  hits.sort((a, b) => a.$1.compareTo(b.$1));
  return [
    for (final (start, name) in hits)
      (name, '\n'.allMatches(code.substring(0, start)).length + 1),
  ];
}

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
    for (final (name, line) in styleMatches(text)) {
      final key = '$path|$name';
      final used = seen[key] = (seen[key] ?? 0) + 1;
      final allowed = allowlist
          .where((a) => a.path == path && a.pattern == name)
          .fold(0, (sum, a) => sum + a.count);
      if (used > allowed) found.add('lib/ui/$path:$line: $name');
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
      final hits = styleMatches(File('lib/ui/${a.path}').readAsStringSync())
          .where((m) => m.$1 == a.pattern)
          .length;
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
      'Color.fromARGB/fromRGBO': 'color: Color.fromARGB(255, 0, 0, 0),',
      'fontFamily: <string>': "fontFamily: 'Mono',",
      'BhcMotionTokens.': 'd: BhcMotionTokens.enter,',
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

    test('catches common style literal spellings at the constructor line', () {
      for (final snippet in [
        'BorderRadius.circular(\n 4)',
        'const Radius.circular(4)',
        'BorderRadius.all(Radius.circular(4))',
        'Color.fromARGB(255, 0, 0, 0)',
        'Color.fromRGBO(0, 0, 0, 1)',
        'Color(\n0xFF000000)',
        'Duration(\nmilliseconds: 90)',
        "fontFamily:\n'Mono'",
      ]) {
        final hits = findStyleLiterals({
          'home/x.dart': '\n$snippet',
        }, allowlist: const []);
        expect(
          hits.first,
          startsWith('lib/ui/home/x.dart:2:'),
          reason: snippet,
        );
      }
    });

    test('ignores block comments and string contents', () {
      for (final snippet in [
        '/* BorderRadius.circular(4) */',
        '/* outer /* nested */ Color(0xFF000000) */',
        "final s = 'Colors.white and BoxShadow(';",
        'final s = "Radius.circular(4)";',
        "final s = '''\nColor(0xFF000000)\n''';",
        r"final s = 'it\'s Colors.red';",
        r"final s = r'\Colors.red';",
        "final s = 'v: \${Colors.transparent}';",
      ]) {
        final hits = findStyleLiterals({
          'home/x.dart': snippet,
        }, allowlist: const []);
        expect(hits, isEmpty, reason: snippet);
      }
    });

    test('code after a comment or string is still scanned', () {
      final hits = findStyleLiterals({
        'home/x.dart': "/* a */ var s = 'x'; var c = Colors.red;\n",
      }, allowlist: const []);
      expect(hits, ['lib/ui/home/x.dart:1: Colors.']);
    });
  });
}
