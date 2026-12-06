import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS ATS allows arbitrary loads (feeds, covers over http: S2 of os-tls) and nothing else', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final ats = RegExp(
      r'<key>NSAppTransportSecurity</key>\s*<dict>(.*?)</dict>',
      dotAll: true,
    ).firstMatch(plist)!.group(1)!;

    expect(
      ats,
      matches(RegExp(r'<key>NSAllowsArbitraryLoads</key>\s*<true/>')),
    );
    // iOS ignores NSAllowsArbitraryLoads (and blocks plain http) when any of
    // these keys is present; NSAllowsArbitraryLoads already covers media and
    // the local network.
    for (final ignored in [
      'NSAllowsArbitraryLoadsForMedia',
      'NSAllowsArbitraryLoadsInWebContent',
      'NSAllowsLocalNetworking',
    ]) {
      expect(ats, isNot(contains('<key>$ignored</key>')), reason: ignored);
    }
  });

  test('macOS ATS allows arbitrary loads: URLSession replaces dart:io', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      matches(
        RegExp(
          r'<key>NSAppTransportSecurity</key>\s*<dict>\s*<key>NSAllowsArbitraryLoads</key>\s*<true/>',
        ),
      ),
    );
  });
}
