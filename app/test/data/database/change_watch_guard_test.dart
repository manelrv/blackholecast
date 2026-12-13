import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Drift shares live streams between `customSelect` watchers with the same SQL
/// and arguments, whatever their `readsFrom`, so two watchers on different
/// tables that both run a bare `SELECT 1` miss each other's changes. Change
/// watchers must go through `watchChanges(owner, tables)` with an owner of
/// their own (lib/data/database/change_watch.dart).
const _fix = 'use watchChanges(owner, tables) from change_watch.dart';

final _bareSelect = RegExp(
  r'''customSelect\(\s*(?:'{1,3}|"{1,3})\s*SELECT\s+1\s*;?\s*(?:'{1,3}|"{1,3})''',
  caseSensitive: false,
);
final _owner = RegExp(r'''watchChanges\(\s*(?:'([^']*)'|"([^"]*)")''');

int _line(String source, int offset) =>
    '\n'.allMatches(source.substring(0, offset)).length + 1;

/// The problems of [sources] (path to content): bare `SELECT 1` watchers and
/// `watchChanges` owners used twice.
List<String> changeWatchProblems(Map<String, String> sources) {
  final problems = <String>[];
  final owners = <String, String>{};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    for (final m in _bareSelect.allMatches(source)) {
      problems.add(
        '$path:${_line(source, m.start)}: bare SELECT 1 in customSelect; $_fix',
      );
    }
    for (final m in _owner.allMatches(source)) {
      final name = (m.group(1) ?? m.group(2))!;
      final where = '$path:${_line(source, m.start)}';
      final first = owners[name];
      if (first == null) {
        owners[name] = where;
      } else {
        problems.add(
          '$where: watchChanges owner "$name" already used at $first; '
          'give each watcher its own owner ($_fix)',
        );
      }
    }
  }
  return problems;
}

void main() {
  test('no change watcher in lib can share a stream by its SQL', () {
    final sources = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          file.path: file.readAsStringSync(),
    };
    expect(sources, isNotEmpty);
    expect(changeWatchProblems(sources), isEmpty);
  });

  test('the guard flags a bare SELECT 1 in any quoting or spacing', () {
    const source = '''
a() => db.customSelect('SELECT 1', readsFrom: {t}).watch();
b() => db.customSelect(
  "select   1 ;",
  readsFrom: {t},
);
c() => db.customSelect(\'\'\'SELECT 1\'\'\', readsFrom: {t});
d() => db.customSelect('SELECT 1 AS mine', readsFrom: {t});
''';
    expect(changeWatchProblems({'x.dart': source}), [
      'x.dart:1: bare SELECT 1 in customSelect; $_fix',
      'x.dart:2: bare SELECT 1 in customSelect; $_fix',
      'x.dart:6: bare SELECT 1 in customSelect; $_fix',
    ]);
  });

  test('the guard flags a watchChanges owner used twice', () {
    const source = '''
a() => db.watchChanges('same', {t});
b() => db.watchChanges("same", {t});
c() => db.watchChanges('other', {t});
''';
    expect(changeWatchProblems({'x.dart': source}), [
      'x.dart:2: watchChanges owner "same" already used at x.dart:1; '
          'give each watcher its own owner ($_fix)',
    ]);
  });
}
