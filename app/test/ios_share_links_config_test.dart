import 'dart:io';

import 'package:blackholecast/domain/share_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// Incoming share links (S8 of `odd/tasks/share-links.md`) are configured in
/// files Dart never loads; these checks keep the native side and the Dart
/// parser from drifting.
void main() {
  test(
    'the iOS app claims the share host and keeps CarPlay and the App Group',
    () {
      final plist = File('ios/Runner/Runner.entitlements').readAsStringSync();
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
      expect(plist, contains('com.apple.developer.carplay-audio'));
      expect(plist, contains('group.com.blackholecast.app'));
    },
  );

  test(
    'every build configuration of the app uses that one entitlements file',
    () {
      final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj')
          .readAsStringSync();
      expect(
        RegExp(r'CODE_SIGN_ENTITLEMENTS = Runner/Runner\.entitlements;')
            .allMatches(pbxproj)
            .length,
        3, // Debug, Release, Profile
      );
    },
  );

  test('the scene delegate forwards web links and the custom scheme', () {
    final swift = File('ios/Runner/SceneDelegate.swift').readAsStringSync();
    expect(swift, contains('NSUserActivityTypeBrowsingWeb'));
    expect(swift, contains('connectionOptions.userActivities'));
    expect(
      swift,
      contains('func scene(_ scene: UIScene, continue userActivity'),
    );
    expect(swift, contains('ShareOpenBridge.shared.open'));
    final app = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(app, contains('"blackholecast/share_open"'));
    expect(app, contains('ShareOpenBridge.shared.attach'));
    expect(app, contains('"$shareHost"'));
  });
}
