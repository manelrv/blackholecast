import 'dart:convert';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:blackholecast/ui/shell/shell_top_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_incoming_opml_source.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
</body></opml>''';

Future<FakeIncomingOpmlSource> _pump(
  WidgetTester tester,
  TargetPlatform platform,
) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1300, 900);
  addTearDown(tester.view.reset);
  final source = FakeIncomingOpmlSource();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    overrides: [
      incomingOpmlSourceProvider.overrideWithValue(source),
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
    ],
  );
  return source;
}

Future<void> _pushBack(WidgetTester tester) async {
  final context = tester.element(find.byType(AppShell));
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(leading: const BackButton(key: Key('back'))),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final back = find.byKey(const Key('back'));

  testWidgets('macOS: a full-window route clears the window controls', (
    tester,
  ) async {
    await _pump(tester, TargetPlatform.macOS);
    await _pushBack(tester);
    expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(shellTopBarHeight));
  });

  testWidgets('macOS: the OPML import opened from Finder clears the controls', (
    tester,
  ) async {
    final source = await _pump(tester, TargetPlatform.macOS);
    source.open(OpenedOpmlFile(fileName: 'a.opml', bytes: utf8.encode(_opml)));
    await tester.pumpAndSettle();
    final button = find.byType(BackButton);
    expect(button, findsOneWidget);
    expect(
      tester.getTopLeft(button).dy,
      greaterThanOrEqualTo(shellTopBarHeight),
    );
  });

  testWidgets('macOS: the shell keeps its layout under the bar', (
    tester,
  ) async {
    await _pump(tester, TargetPlatform.macOS);
    expect(tester.getSize(find.byKey(const ValueKey('top-bar'))).height, 52);
    expect(tester.getTopLeft(find.byKey(const ValueKey('sidebar'))).dy, 52);
    final media = MediaQuery.of(
      tester.element(find.byKey(const ValueKey('sidebar'))),
    );
    expect(media.padding.top, 0);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('$platform: a full-window route is unchanged', (tester) async {
      await _pump(tester, platform);
      await _pushBack(tester);
      expect(tester.getTopLeft(back).dy, lessThan(shellTopBarHeight));
    });
  }
}
