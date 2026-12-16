import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CarPlay is configured in iOS files Dart never loads; these checks keep the
/// entitlement, the scene and the delegate class from drifting (T1 of
/// `odd/tasks/carplay.md`).
void main() {
  test('the app has the CarPlay audio entitlement and keeps the App Group', () {
    final plist = File('ios/Runner/Runner.entitlements').readAsStringSync();
    expect(
      plist,
      matches(
        RegExp(r'<key>com\.apple\.developer\.carplay-audio</key>\s*<true/>'),
      ),
    );
    expect(plist, contains('com.apple.security.application-groups'));
  });

  test('Info.plist declares the CarPlay scene next to the window scene', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(
      plist,
      matches(
        RegExp(
          r'<key>CPTemplateApplicationSceneSessionRoleApplication</key>\s*<array>\s*<dict>'
          r'(?:(?!</dict>).)*?<key>UISceneClassName</key>\s*<string>CPTemplateApplicationScene</string>'
          r'(?:(?!</dict>).)*?<key>UISceneDelegateClassName</key>\s*<string>\$\(PRODUCT_MODULE_NAME\)\.CarPlaySceneDelegate</string>',
          dotAll: true,
        ),
      ),
    );
    expect(plist, contains(r'$(PRODUCT_MODULE_NAME).SceneDelegate'));
  });

  test('CarPlaySceneDelegate exists and is built into the Runner target', () {
    final swift = File('ios/Runner/CarPlaySceneDelegate.swift')
        .readAsStringSync();
    expect(
      swift,
      contains(
        'class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate',
      ),
    );
    expect(swift, contains('CPTabBarTemplate'));
    final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    expect(pbxproj, contains('CarPlaySceneDelegate.swift in Sources'));
  });

  test('the CarPlay bridge uses the channel, handles changed and is built', () {
    final bridge = File('ios/Runner/CarPlayBridge.swift').readAsStringSync();
    expect(bridge, contains('"blackholecast/carplay"'));
    expect(bridge, contains('"changed"'));
    expect(bridge, contains('"children"'));
    expect(bridge, contains('"play"'));
    // T7: the cached cover file is read from disk, newest download first.
    expect(bridge, contains('"artPath"'));
    expect(bridge, contains('queued.removeLast()'));
    // A cached file alone loads (http covers come without artUri).
    expect(
      File('ios/Runner/CarPlaySceneDelegate.swift').readAsStringSync(),
      contains('node.artUri ?? node.artPath'),
    );
    final app = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(app, contains('CarPlayBridge.shared.attach(messenger:'));
    final scene = File('ios/Runner/CarPlaySceneDelegate.swift')
        .readAsStringSync();
    expect(scene, contains('CPNowPlayingTemplate.shared'));
    expect(scene, contains('updateSections'));
    final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj')
        .readAsStringSync();
    expect(pbxproj, contains('CarPlayBridge.swift in Sources'));
  });

  test('one engine: no storyboard (implicit engine), both scenes start it', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    // A storyboard FlutterViewController would create a second, implicit
    // engine that registers audio_service again.
    expect(plist, isNot(contains('UISceneStoryboardFile')));
    expect(plist, isNot(contains('UIMainStoryboardFile')));
    final app = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(app, isNot(contains('FlutterImplicitEngineDelegate')));
    expect(app, contains('func startEngine()'));
    // run() before registration (Flutter 3.50 drops handlers set before it).
    expect(
      app.indexOf('engine.run()'),
      lessThan(app.indexOf('GeneratedPluginRegistrant.register(with: engine)')),
    );
    expect(
      File('ios/Runner/SceneDelegate.swift').readAsStringSync(),
      allOf(
        contains('FlutterViewController(engine: engine'),
        contains('loadDefaultSplashScreenView()'),
      ),
    );
    expect(
      File('ios/Runner/CarPlaySceneDelegate.swift').readAsStringSync(),
      contains('.startEngine()'),
    );
    expect(
      File('ios/Runner/CarPlayBridge.swift').readAsStringSync(),
      contains('"ready"'),
    );
  });

  test('T10: Now Playing observer per connection, options set the remote '
      'command intervals', () {
    final scene = File('ios/Runner/CarPlaySceneDelegate.swift')
        .readAsStringSync();
    expect(scene, contains('CPNowPlayingTemplateObserver'));
    expect(scene, contains('template.add(self)'));
    expect(scene, contains('CPNowPlayingTemplate.shared.remove(self)'));
    expect(scene, contains('nowPlayingTemplateUpNextButtonTapped'));
    expect(scene, contains('nowPlayingTemplateAlbumArtistButtonTapped'));
    expect(scene, contains('CPNowPlayingPlaybackRateButton'));
    // The rate button asks Dart for the next speed; the system does not cycle.
    expect(scene, isNot(contains('CPNowPlayingPlaybackRateButton { _ in }')));
    expect(scene, contains('CarPlayBridge.shared.cycleSpeed'));
    // A live station (D52) has no queue, no podcast and no speed.
    expect(scene, contains('isUpNextButtonEnabled = !live'));
    expect(scene, contains('isAlbumArtistButtonEnabled = !live'));
    expect(scene, contains('live ? [] : [CPNowPlayingPlaybackRateButton'));
    expect(scene, contains('CarPlayBridge.shared.onLiveChanged'));
    expect(scene, contains('header: \$0.header'));
    final bridge = File('ios/Runner/CarPlayBridge.swift').readAsStringSync();
    expect(bridge, contains('"playbackOptions"'));
    expect(bridge, contains('"nowPlayingPodcast"'));
    expect(bridge, contains('"cycleSpeed"'));
    expect(bridge, contains('"skipBackSeconds"'));
    expect(bridge, contains('"skipForwardSeconds"'));
    expect(bridge, contains('"live"'));
    expect(bridge, contains('"section"'));
    expect(bridge, contains('skipBackwardCommand.preferredIntervals'));
    expect(bridge, contains('skipForwardCommand.preferredIntervals'));
    expect(
      bridge,
      contains('changePlaybackRateCommand.supportedPlaybackRates'),
    );
  });

  test('CarPlay keeps the section headers of a single section', () {
    final scene = File('ios/Runner/CarPlaySceneDelegate.swift')
        .readAsStringSync();
    expect(scene, isNot(contains('groups.count > 1')));
    expect(scene, contains('groups.allSatisfy({ \$0.header != nil })'));
  });
}
