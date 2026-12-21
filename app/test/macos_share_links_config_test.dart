import 'dart:io';

import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// Incoming share links on macOS (T5, S8 of `odd/tasks/share-links.md`) are
/// configured in files Dart never loads; these checks keep the native side and
/// the Dart parser from drifting.
void main() {
  test(
    'the release entitlements claim the share host and keep the sandbox',
    () {
      final plist = File('macos/Runner/Release.entitlements')
          .readAsStringSync();
      expect(
        plist,
        matches(
          RegExp(
            r'<key>com\.apple\.developer\.associated-domains</key>\s*<array>\s*'
            '<string>applinks:$shareHost</string>'
            r'\s*</array>',
          ),
        ),
      );
      expect(plist, contains('com.apple.security.app-sandbox'));
      expect(plist, contains('com.apple.security.network.client'));
    },
  );

  test('Debug and Profile stay free of the restricted entitlement, so they '
      'build ad hoc without a provisioning profile', () {
    final plist = File('macos/Runner/DebugProfile.entitlements')
        .readAsStringSync();
    expect(plist, isNot(contains('com.apple.developer.')));
    expect(plist, contains('com.apple.security.app-sandbox'));
  });

  test('every build configuration signs with one of those two files', () {
    final pbxproj = File('macos/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    final used = RegExp(r'CODE_SIGN_ENTITLEMENTS = (Runner/\w+\.entitlements);')
        .allMatches(pbxproj)
        .map((m) => m.group(1))
        .toSet();
    expect(used, {
      'Runner/DebugProfile.entitlements',
      'Runner/Release.entitlements',
    });
  });

  test('Info.plist registers the $shareScheme URL scheme', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      matches(
        RegExp(
          r'<key>CFBundleURLTypes</key>\s*<array>\s*<dict>[\s\S]*?'
          r'<key>CFBundleURLSchemes</key>\s*<array>\s*'
          '<string>$shareScheme</string>'
          r'\s*</array>',
        ),
      ),
    );
    // The OPML document type stays.
    expect(plist, contains('org.opml.opml'));
  });

  test('the app delegate forwards web links and the custom scheme', () {
    final swift = File('macos/Runner/AppDelegate.swift').readAsStringSync();
    expect(swift, contains('NSUserActivityTypeBrowsingWeb'));
    expect(swift, contains('restorationHandler'));
    expect(swift, contains('open urls: [URL]'));
    expect(swift, contains('ShareOpenBridge.shared.open'));
    expect(swift, contains('"blackholecast/share_open"'));
    expect(swift, contains('"$shareHost"'));
    final window = File('macos/Runner/MainFlutterWindow.swift')
        .readAsStringSync();
    expect(window, contains('ShareOpenBridge.shared.attach'));
  });
}
