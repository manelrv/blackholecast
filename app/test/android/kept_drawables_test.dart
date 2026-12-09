import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Release builds shrink resources, and Android finds these drawables by name
/// at run time, so R8 sees no reference and drops them unless `keep.xml` keeps
/// them. A missing notification icon makes every playback state update fail
/// natively (no notification, no foreground service, playback killed).
void main() {
  test('every app drawable referenced by name is kept in release builds', () {
    final keep = File('android/app/src/main/res/raw/keep.xml')
        .readAsStringSync();
    final patterns = [
      for (final m in RegExp(r'@drawable/([\w*]+)').allMatches(keep))
        RegExp('^${m.group(1)!.replaceAll('*', r'\w*')}\$'),
    ];
    final appDrawables = {
      for (final f in Directory('android/app/src/main/res/drawable').listSync())
        f.uri.pathSegments.last.split('.').first,
    };
    final referenced = <String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final m in RegExp(
        r'''['"]drawable/(\w+)['"]''',
      ).allMatches(file.readAsStringSync())) {
        referenced.add(m.group(1)!);
      }
    }
    final ours = referenced.where(appDrawables.contains).toList()..sort();
    expect(ours, contains('ic_bookmark_notification'));
    for (final name in ours) {
      expect(
        patterns.any((p) => p.hasMatch(name)),
        isTrue,
        reason: '$name is looked up by name but not kept in keep.xml',
      );
    }
  });
}
