import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS ATS allows arbitrary loads (feeds, covers over http: S2 of os-tls) and keeps the older keys (S9)', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final ats = RegExp(
      r'<key>NSAppTransportSecurity</key>\s*<dict>(.*?)</dict>',
      dotAll: true,
    ).firstMatch(plist)!.group(1)!;

    expect(
      ats,
      matches(RegExp(r'<key>NSAllowsLocalNetworking</key>\s*<true/>')),
    );
    expect(
      ats,
      matches(RegExp(r'<key>NSAllowsArbitraryLoadsForMedia</key>\s*<true/>')),
    );
    expect(
      ats,
      matches(RegExp(r'<key>NSAllowsArbitraryLoads</key>\s*<true/>')),
    );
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
