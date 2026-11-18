import 'dart:io';

import 'package:blackholecast/app/app_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appVersion equals the pubspec version name without the build', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([^\s+]+)',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull);
    expect(appVersion, match!.group(1));
  });

  test('userAgent is BlackholeCast/<version>', () {
    expect(userAgent, 'BlackholeCast/$appVersion');
  });
}
