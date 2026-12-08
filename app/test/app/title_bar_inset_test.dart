import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/bookmarks/bookmarks_screen.dart';
import 'package:blackholecast/ui/player/player_cover.dart';
import 'package:blackholecast/ui/player/player_controls.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/shell/player_only_view.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:blackholecast/ui/widgets/bhc_app_bar.dart';
import 'package:blackholecast/ui/widgets/screen_header.dart';
import 'package:blackholecast/ui/shell/shell_top_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_desktop_window.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_incoming_opml_source.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
</body></opml>''';

final _podcast = podcastOf(
  'Alpha',
  episodes: [episodeOf('Pilot', duration: const Duration(minutes: 10))],
);

/// What a pushed route is, for the title-bar row checks.
typedef _Route = ({String name, Widget Function() screen, Type type});

final _routes = <_Route>[
  (name: 'player', screen: PlayerScreen.new, type: PlayerScreen),
  (
    name: 'podcast',
    screen: () => PodcastScreen(podcast: _podcast),
    type: PodcastScreen,
  ),
  (name: 'bookmarks', screen: BookmarksScreen.new, type: BookmarksScreen),
  (name: 'queue', screen: QueueScreen.new, type: QueueScreen),
  (name: 'settings', screen: SettingsScreen.new, type: SettingsScreen),
];

/// Pumps the app on [platform] and pushes [route] above the shell, the way
/// the mini player does.
Future<FakeDesktopWindow> _pumpRoute(
  WidgetTester tester,
  TargetPlatform platform,
  _Route route, {
  Size size = const Size(1300, 900),
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final window = FakeDesktopWindow();
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([_podcast]),
    player: player,
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
      desktopWindowProvider.overrideWithValue(window),
    ],
  );
  player.emit(
    PlaybackState(
      podcast: _podcast,
      episode: _podcast.episodes.single,
      playing: true,
      position: Duration.zero,
      duration: const Duration(minutes: 10),
    ),
  );
  await tester.pumpAndSettle();
  final context = tester.element(find.byType(AppShell));
  unawaited(
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(builder: (_) => route.screen())),
  );
  await tester.pumpAndSettle();
  return window;
}

/// The route's bar: an `AppBar`, or the `ScreenHeader` of the screens that
/// have a header instead.
Finder _barType(_Route route) =>
    route.type == PlayerScreen || route.type == PodcastScreen
    ? find.byType(AppBar)
    : find.byType(ScreenHeader);

Finder _backIn(Type screen) =>
    find.descendant(of: find.byType(screen), matching: find.byType(BackButton));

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
        appBar: BhcAppBar(leading: const BackButton(key: Key('back'))),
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
    // The bar is the title-bar row: the top of the window, after the traffic
    // lights, centred with them.
    expect(find.byType(AppBar), findsOneWidget);
    expect(tester.getTopLeft(find.byType(AppBar)).dy, 0);
    expect(
      tester.getTopLeft(back).dx,
      greaterThanOrEqualTo(shellTopBarLeadingInset),
    );
    expect(tester.getCenter(back).dy, shellTopBarHeight / 2);
  });

  testWidgets('macOS: the OPML import opened from Finder clears the controls', (
    tester,
  ) async {
    final source = await _pump(tester, TargetPlatform.macOS);
    source.open(OpenedOpmlFile(fileName: 'a.opml', bytes: utf8.encode(_opml)));
    await tester.pumpAndSettle();
    final button = find.byType(BackButton);
    expect(button, findsOneWidget);
    expect(tester.getTopLeft(button).dx, greaterThanOrEqualTo(78));
    expect(tester.getCenter(button).dy, 26);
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

  // The title-bar row is 52 dp (`shellTopBarHeight`): its centre, y = 26, is
  // the traffic lights' and the shell top bar's.
  for (final route in _routes) {
    testWidgets('macOS: the ${route.name} bar is the title-bar row', (
      tester,
    ) async {
      final window = await _pumpRoute(tester, TargetPlatform.macOS, route);
      final screen = find.byType(route.type);
      expect(screen, findsOneWidget);
      // No band above the bar: it is at the window's top.
      final bar = find.descendant(of: screen, matching: _barType(route));
      expect(bar, findsOneWidget);
      expect(tester.getTopLeft(bar).dy, 0);
      final button = _backIn(route.type);
      expect(button, findsOneWidget);
      expect(
        tester.getTopLeft(button).dx,
        greaterThanOrEqualTo(shellTopBarLeadingInset),
      );
      expect(tester.getCenter(button).dy, shellTopBarHeight / 2);
      // The bar's empty area moves the window and a double tap zooms it.
      await tester.dragFrom(const Offset(700, 26), const Offset(100, 0));
      expect(window.calls, contains('startDrag'));
      await tester.tapAt(const Offset(700, 26));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(700, 26));
      await tester.pumpAndSettle();
      expect(window.calls, contains('zoom'));
    });

    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.iOS,
    ]) {
      testWidgets('$platform: the ${route.name} bar is unchanged', (
        tester,
      ) async {
        final window = await _pumpRoute(tester, platform, route);
        final button = _backIn(route.type);
        expect(button, findsOneWidget);
        // The bar is where it was, before the content: nothing drags the
        // window from it.
        if (_barType(route) == find.byType(AppBar)) {
          expect(tester.getTopLeft(button).dx, lessThan(16));
          expect(tester.getCenter(button).dy, 28);
        }
        expect(find.byKey(const ValueKey('title-bar-drag')), findsNothing);
        expect(window.calls, isEmpty);
      });
    }
  }

  testWidgets('macOS: the full player\'s glow reaches the top of the window', (
    tester,
  ) async {
    await _pumpRoute(tester, TargetPlatform.macOS, _routes.first);
    expect(tester.getTopLeft(find.byKey(const ValueKey('player-glow'))).dy, 0);
    final bar = tester.widget<AppBar>(
      find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byType(AppBar),
      ),
    );
    expect(bar.backgroundColor, const Color(0x00000000));
  });

  // The ring and the title start below the bar (the glow may run behind it)
  // at every size: a phone-size window must not draw the cover under the back
  // button and the title.
  final sizes = <(TargetPlatform, Size, bool)>[
    (TargetPlatform.macOS, const Size(560, 550), false),
    (TargetPlatform.macOS, const Size(400, 700), false),
    (TargetPlatform.macOS, const Size(800, 500), true),
    (TargetPlatform.iOS, const Size(390, 844), false),
  ];
  for (final (platform, size, large) in sizes) {
    testWidgets('$platform ${size.width.toInt()}x${size.height.toInt()}: '
        'the player content starts below the bar', (tester) async {
      await _pumpRoute(tester, platform, _routes.first, size: size);
      expect(tester.takeException(), isNull);
      final bar = find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byType(AppBar),
      );
      final barBottom = tester.getBottomLeft(bar).dy;
      // (A short window has no ring at all.)
      if (find.byType(PlayerCover).evaluate().isNotEmpty) {
        expect(
          tester.getTopLeft(find.byType(PlayerCover)).dy,
          greaterThanOrEqualTo(barBottom),
        );
      }
      expect(
        tester.getTopLeft(find.text('Pilot').first).dy,
        greaterThanOrEqualTo(barBottom),
      );
      // The actions are the same as before the title-bar row: the player-only
      // button only from 600 dp up (not a phone).
      expect(
        find.byKey(const ValueKey('player-only-enter')),
        large || size.width >= 600 ? findsOneWidget : findsNothing,
      );
      expect(find.byKey(const ValueKey('player-bookmark')), findsOneWidget);
      expect(find.byTooltip('Open the queue'), findsOneWidget);
      if (platform == TargetPlatform.macOS) {
        // The glow still reaches the top of the window.
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('player-glow'))).dy,
          0,
        );
      }
    });
  }

  // A short window: the ring would be smaller than the compact player's
  // minimum (`PlayerOnlyView.minRing`), so there is none and the room goes to
  // the title and the controls; with room for it the ring stays.
  for (final size in const [Size(900, 500), Size(560, 440)]) {
    testWidgets('macOS ${size.width.toInt()}x${size.height.toInt()}: '
        'no ring when it would be tiny', (tester) async {
      await _pumpRoute(tester, TargetPlatform.macOS, _routes.first, size: size);
      expect(tester.takeException(), isNull);
      expect(find.byType(PlayerCover), findsNothing);
      expect(find.text('Pilot'), findsWidgets);
      expect(find.byType(PlayerTransport), findsOneWidget);
      expect(find.byType(PlayerSeekBar), findsOneWidget);
    });
  }

  for (final size in const [Size(900, 700), Size(560, 480)]) {
    testWidgets('macOS ${size.width.toInt()}x${size.height.toInt()}: '
        'a ring of ${PlayerOnlyView.minRing.toInt()} or more is shown', (
      tester,
    ) async {
      await _pumpRoute(tester, TargetPlatform.macOS, _routes.first, size: size);
      expect(tester.takeException(), isNull);
      expect(find.byType(PlayerCover), findsOneWidget);
    });
  }
}
