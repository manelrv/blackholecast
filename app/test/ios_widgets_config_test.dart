import 'dart:io';

import 'package:blackholecast/data/widget/widget_commands.dart';
import 'package:blackholecast/data/widget/widget_publisher.dart';
import 'package:flutter_test/flutter_test.dart';

/// The iOS widget extension is configured in files Dart never loads; these
/// checks keep its contract with the app from drifting (S2 to S5 of
/// `odd/tasks/ios-widgets.md`).
void main() {
  final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj')
      .readAsStringSync();

  test('the app and the extension share the App Group the Dart side uses', () {
    for (final path in [
      'ios/Runner/Runner.entitlements',
      'ios/BlackholeCastWidgets/BlackholeCastWidgets.entitlements',
    ]) {
      final plist = File(path).readAsStringSync();
      expect(
        plist,
        matches(
          RegExp(
            r'<key>com\.apple\.security\.application-groups</key>\s*<array>\s*<string>'
            '$iosAppGroupId'
            r'</string>\s*</array>',
          ),
        ),
        reason: path,
      );
    }
    final swift = File('ios/BlackholeCastWidgets/WidgetData.swift')
        .readAsStringSync();
    expect(swift, contains('static let appGroup = "$iosAppGroupId"'));
    expect(swift, contains('static let kind = "$iosWidgetKind"'));
  });

  test('every key the Dart publisher stores is read by the Swift widget', () {
    final swift = File('ios/BlackholeCastWidgets/WidgetData.swift')
        .readAsStringSync();
    final swiftKeys = RegExp(r'static let \w+ = "([a-z_]+)"')
        .allMatches(swift)
        .map((m) => m.group(1)!)
        .toSet();
    const dartKeys = [
      WidgetKeys.hasEpisode,
      WidgetKeys.title,
      WidgetKeys.podcast,
      WidgetKeys.playing,
      WidgetKeys.positionMs,
      WidgetKeys.durationMs,
      WidgetKeys.nextTitle,
      WidgetKeys.skipForwardSeconds,
      WidgetKeys.artworkPath,
      WidgetKeys.publishedAtMs,
      WidgetKeys.labelNothingPlaying,
      WidgetKeys.labelOpenApp,
      WidgetKeys.labelUpNext,
      WidgetKeys.labelPlaying,
      WidgetKeys.labelPaused,
      WidgetKeys.labelPlay,
      WidgetKeys.labelPause,
      WidgetKeys.labelSkipForward,
      WidgetKeys.labelElapsed,
      WidgetKeys.labelRemaining,
    ];
    expect(swiftKeys, containsAll(dartKeys));
  });

  test('the widget buttons use the channel and ids of the Swift side', () {
    final bridge = File('ios/Runner/WidgetCommandBridge.swift')
        .readAsStringSync();
    expect(bridge, contains('"blackholecast/widget_commands"'));
    final intents = File('ios/BlackholeCastWidgets/WidgetIntents.swift')
        .readAsStringSync();
    for (final command in WidgetCommand.values) {
      expect(intents, contains('run("${command.id}")'));
    }
    expect(intents, contains('AudioPlaybackIntent'));
  });

  test(
    'a tap on the widget reaches the player through the shortcut channel',
    () {
      final scene = File('ios/Runner/SceneDelegate.swift').readAsStringSync();
      expect(scene, contains('ShortcutBridge.shared.run("player")'));
      final views = File('ios/BlackholeCastWidgets/WidgetViews.swift')
          .readAsStringSync();
      expect(views, contains('blackholecast://player'));
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('<string>blackholecast</string>'));
      // Flutter deep linking stays off (PR #152): the URL never reaches the router.
      expect(
        plist,
        matches(RegExp(r'<key>FlutterDeepLinkingEnabled</key>\s*<false/>')),
      );
    },
  );

  test(
    'the extension: bundle id, iOS 16, embedded in the app, same team settings',
    () {
      expect(
        RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = com\.blackholecast\.app\.widgets;')
            .allMatches(pbxproj)
            .length,
        3,
        reason: 'Debug, Release and Profile',
      );
      expect(
        RegExp(r'CODE_SIGN_ENTITLEMENTS = Runner/Runner\.entitlements;')
            .allMatches(pbxproj)
            .length,
        3,
      );
      expect(
        RegExp(
          r'CODE_SIGN_ENTITLEMENTS = BlackholeCastWidgets/BlackholeCastWidgets\.entitlements;',
        ).allMatches(pbxproj).length,
        3,
      );
      expect(pbxproj, contains('Embed Foundation Extensions'));
      expect(pbxproj, contains('dstSubfolderSpec = 13;'));
      expect(pbxproj, contains('com.apple.product-type.app-extension'));
      // The extension takes the team and version from the same xcconfig files
      // as the app (Signing.xcconfig, FLUTTER_BUILD_NAME).
      final extension = RegExp(
        r'/\* Begin XCBuildConfiguration section \*/.*?/\* End XCBuildConfiguration section \*/',
        dotAll: true,
      ).firstMatch(pbxproj)!.group(0)!;
      final blocks = RegExp(
        r'baseConfigurationReference = (\w+) /\* (\w+)\.xcconfig \*/;\s*buildSettings = \{[^}]*?PRODUCT_BUNDLE_IDENTIFIER = com\.blackholecast\.app\.widgets;',
        dotAll: true,
      ).allMatches(extension).toList();
      expect(
        blocks,
        hasLength(3),
        reason: 'every configuration has an xcconfig',
      );
      for (final block in blocks) {
        expect(['Debug', 'Release'], contains(block.group(2)));
      }
      final info = File('ios/BlackholeCastWidgets/Info.plist')
          .readAsStringSync();
      expect(info, contains('com.apple.widgetkit-extension'));
      expect(info, contains(r'$(FLUTTER_BUILD_NAME)'));
      expect(info, contains('SpaceGrotesk-Medium.ttf'));
      expect(
        RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = 16\.0;')
            .allMatches(pbxproj)
            .length,
        greaterThanOrEqualTo(6),
      );
    },
  );

  test('the extension bundles the app\'s own Space Grotesk files', () {
    for (final font in ['SpaceGrotesk-Medium.ttf', 'SpaceGrotesk-Bold.ttf']) {
      expect(File('assets/fonts/space_grotesk/$font').existsSync(), isTrue);
      expect(pbxproj, contains('../../assets/fonts/space_grotesk/$font'));
    }
  });

  test('the extension has no hard-coded user-facing strings besides its gallery ones', () {
    final views = File('ios/BlackholeCastWidgets/WidgetViews.swift')
        .readAsStringSync();
    // Every Text(...) shows a label, a title or a number, never a literal.
    final literals = RegExp(r'Text\("(?!\\\()([^"]+)"\)').allMatches(views);
    expect(literals, isEmpty);
    for (final lang in ['en', 'es', 'ca']) {
      final strings = File(
        'ios/BlackholeCastWidgets/$lang.lproj/Localizable.strings',
      ).readAsStringSync();
      for (final key in [
        'widget.displayName',
        'widget.description',
        'widget.nothingPlaying',
        'widget.openApp',
        'widget.intent.toggle',
        'widget.intent.skipForward',
      ]) {
        expect(strings, contains('"$key"'), reason: '$lang $key');
      }
    }
  });

  test('S2: the large widget keeps skip with an empty queue', () {
    final large = File('ios/BlackholeCastWidgets/WidgetViews.swift')
        .readAsStringSync()
        .split('struct LargeView: View {')[1]
        .split('// MARK: - Lock screen')[0];
    // Remove the whole `if let next ... { ... }` block, whatever the
    // indentation, by matching its braces.
    final start = large.indexOf(RegExp(r'if let next\b'));
    expect(start, greaterThanOrEqualTo(0));
    final open = large.indexOf('{', start);
    var depth = 0;
    var end = open;
    for (var i = open; i < large.length; i++) {
      if (large[i] == '{') depth++;
      if (large[i] == '}' && --depth == 0) {
        end = i + 1;
        break;
      }
    }
    final withoutQueue = large.replaceRange(start, end, '');
    expect(withoutQueue, contains('SkipForwardControl('));
  });

  test('S4: Runner localizes both widget intent titles like the extension', () {
    Map<String, String> read(String path) => {
      for (final m in RegExp(
        r'^"([^"]+)"\s*=\s*"([^"]*)";',
        multiLine: true,
      ).allMatches(File(path).readAsStringSync()))
        m.group(1)!: m.group(2)!,
    };
    for (final language in ['en', 'es', 'ca']) {
      final runner = read('ios/Runner/$language.lproj/Localizable.strings');
      final extension = read(
        'ios/BlackholeCastWidgets/$language.lproj/Localizable.strings',
      );
      for (final key in ['widget.intent.toggle', 'widget.intent.skipForward']) {
        expect(extension[key], isNotNull, reason: '$language: $key');
        expect(runner[key], extension[key], reason: '$language: $key');
      }
    }
  });

  test('an intent ends only after Dart has published the new state', () {
    // WidgetKit reloads the widget when the intent ends; if it ended before
    // the pause was published, the timeline would still project the old
    // "playing" state and the ring would keep advancing.
    final bridge = File('ios/Runner/WidgetCommandBridge.swift')
        .readAsStringSync();
    expect(bridge, contains('func run(_ id: String) async'));
    expect(
      bridge,
      matches(RegExp(r'invokeMethod\("run", arguments: id\) \{ _ in')),
    );
    expect(bridge, contains('answerTimeout'));
    final intents = File('ios/BlackholeCastWidgets/WidgetIntents.swift')
        .readAsStringSync();
    expect(intents, contains('await WidgetCommandBridge.shared.run('));
  });

  test('the times move by themselves while playing and the views never read the clock', () {
    final views = File('ios/BlackholeCastWidgets/WidgetViews.swift')
        .readAsStringSync();
    // Elapsed and remaining are time-based views over the published position
    // (no reload needed); the ring is drawn from the entry.
    expect(
      views,
      contains('Text(timerInterval: range, pauseTime: nil, countsDown: false'),
    );
    expect(
      views,
      contains('Text(timerInterval: range, pauseTime: nil, countsDown: true'),
    );
    // Reading Date() while a view is built would freeze at the last build.
    expect(views, isNot(contains('Date()')));
    expect(views, isNot(contains('Date.now')));
    final data = File('ios/BlackholeCastWidgets/WidgetData.swift')
        .readAsStringSync();
    // The anchor is the published position at the published time, in the
    // units the Dart publisher writes (epoch milliseconds, milliseconds).
    expect(data, contains('publishedAt.addingTimeInterval(-position)'));
    expect(data, contains(r'$0 / 1000'));
    expect(data, contains('static let entryInterval: TimeInterval = 15'));
    expect(data, contains('static let freshness: TimeInterval = 150'));
  });
}
