import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

/// The key/value pairs of an entitlements plist (`key:<name>`, `true:`).
List<String> _entries(String path) {
  final plist = XmlDocument.parse(File(path).readAsStringSync());
  return [
    for (final e in plist.rootElement.getElement('dict')!.childElements)
      '${e.name.local}:${e.innerText.trim()}',
  ];
}

void main() {
  test('the macOS release build has only the entitlements it needs', () {
    expect(
      _entries('macos/Runner/Release.entitlements'),
      unorderedEquals([
        'key:com.apple.security.app-sandbox',
        'true:',
        'key:com.apple.security.network.client',
        'true:',
        'key:com.apple.security.files.user-selected.read-write',
        'true:',
        'key:com.apple.developer.associated-domains',
        'array:applinks:share.blackholecast.com',
      ]),
    );
  });

  test('debug-only entitlements stay out of the release build', () {
    final release = _entries('macos/Runner/Release.entitlements');
    for (final debugOnly in [
      'key:com.apple.security.cs.allow-jit',
      'key:com.apple.security.network.server',
      'key:com.apple.security.cs.disable-library-validation',
      'key:com.apple.security.get-task-allow',
    ]) {
      expect(release, isNot(contains(debugOnly)), reason: debugOnly);
    }
  });
}
