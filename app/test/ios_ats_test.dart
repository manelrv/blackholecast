import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS ATS allows local networking and keeps media loads (S9)', () {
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
    expect(ats, isNot(contains('<key>NSAllowsArbitraryLoads</key>')));
  });
}
