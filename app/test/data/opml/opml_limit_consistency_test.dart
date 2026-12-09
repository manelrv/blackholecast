import 'dart:io';

import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// The native "open with" bridges reject files before Dart sees them, so
/// their limits must match [opmlMaxBytes].
void main() {
  const limits = {
    'ios/Runner/AppDelegate.swift': 'maxBytes',
    'macos/Runner/AppDelegate.swift': 'maxBytes',
    'android/app/src/main/kotlin/com/blackholecast/app/OpmlOpenBridge.kt':
        'MAX_BYTES',
  };

  for (final MapEntry(key: path, value: name) in limits.entries) {
    test('$path uses the Dart OPML limit', () {
      final source = File(path).readAsStringSync();
      final declaration = RegExp(
        '\\b$name\\s*=\\s*(\\d+)\\s*\\*\\s*(\\d+)\\s*\\*\\s*(\\d+)',
      ).firstMatch(source);
      expect(declaration, isNotNull, reason: 'Missing $name in $path');
      final bytes = [
        for (var i = 1; i <= 3; i++) int.parse(declaration!.group(i)!),
      ].reduce((a, b) => a * b);
      expect(bytes, opmlMaxBytes, reason: '$name in $path');
    });
  }
}
