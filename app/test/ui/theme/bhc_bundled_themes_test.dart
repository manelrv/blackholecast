import 'dart:io';

import 'package:blackholecast/ui/theme/bhc_bundled_themes.dart';
import 'package:blackholecast/ui/theme/bhc_theme_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every bundled theme asset loads with no problems', () {
    expect(bhcBundledThemeAssets, isNotEmpty);
    for (final asset in bhcBundledThemeAssets) {
      final load = BhcThemeFile.loadOrStandard(File(asset).readAsStringSync());
      expect(load.problems, isEmpty, reason: asset);
    }
  });

  test('the loader returns every bundled theme, ids unique', () async {
    final themes = await loadBundledThemes();
    expect(themes, hasLength(bhcBundledThemeAssets.length));
    expect(themes.map((t) => t.id).toSet(), hasLength(themes.length));
    expect(themes.map((t) => t.id), [
      'standard',
      'terminal-fosforo',
      'escritorio-chaflan',
    ]);
  });

  test('every file in assets/themes is listed and registered', () {
    final files = Directory('assets/themes')
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .toSet();
    expect(files, bhcBundledThemeAssets.toSet());
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final asset in bhcBundledThemeAssets) {
      expect(pubspec, contains('- $asset'));
    }
  });
}
