import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'bhc_theme_file.dart';

/// The theme files bundled with the app, in the order the theme picker lists
/// them. The one list of them: a file is registered in `pubspec.yaml` and
/// named here, never found by scanning a directory.
const List<String> bhcBundledThemeAssets = [
  'assets/themes/standard.json',
  'assets/themes/terminal-fosforo.json',
  'assets/themes/escritorio-chaflan.json',
];

/// Loads the bundled themes with [BhcThemeFile.loadOrStandard]. A file that
/// fails the strict loader logs its problems and is left out of the list.
Future<List<BhcThemeFile>> loadBundledThemes({AssetBundle? bundle}) async {
  final themes = <BhcThemeFile>[];
  for (final asset in bhcBundledThemeAssets) {
    final load = BhcThemeFile.loadOrStandard(
      await (bundle ?? rootBundle).loadString(asset),
    );
    if (load.problems.isNotEmpty) {
      debugPrint('Theme $asset rejected: ${load.problems.join('; ')}');
      continue;
    }
    themes.add(load.theme);
  }
  return themes;
}
