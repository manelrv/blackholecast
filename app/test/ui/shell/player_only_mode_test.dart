import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/player/speed_sheet.dart' show SpeedSheet;
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/shell/now_playing_column.dart';
import 'package:blackholecast/ui/shell/player_only_view.dart';
import 'package:blackholecast/ui/shell/shell_top_bar.dart'
    show shellTopBarHeight, shellTopBarLeadingInset;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:blackholecast/ui/player/player_controls.dart'
    show PlayerSeekBar;
import 'package:blackholecast/ui/player/player_cover.dart' show PlayerCover;
import 'package:blackholecast/ui/theme/bhc_tokens.dart' show BhcSpacing;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_bookmark_repository.dart';
import '../../support/fake_desktop_window.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const macServices = PlatformServices(
  nativeAudioEngine: false,
  androidEffects: false,
  backgroundRefresh: false,
  quickActions: false,
  appIntents: false,
  windowControls: false,
  homeWidget: false,
  desktopWindow: true,
  menuBar: false,
  unifiedTitleBar: true,
  onDeviceTranscription: false,
);

final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

final view = find.byKey(const ValueKey('player-only'));
final enter = find.byTooltip(l10n.shellPlayerOnlyEnter);
final exit = find.byTooltip(l10n.shellPlayerOnlyExit);

Future<FakeEpisodePlayer> pump(
  WidgetTester tester,
  double width, {
  double height = 900,
  ShellTab tab = ShellTab.home,
  FakeBookmarkRepository? bookmarks,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: tab,
    player: player,
    bookmarks: bookmarks,
    overrides: overrides,
  );
  await load(tester, player);
  return player;
}

Future<void> load(WidgetTester tester, FakeEpisodePlayer player) async {
  player.emit(
    PlaybackState(
      podcast: alpha,
      episode: alpha.episodes.single,
      playing: true,
      duration: const Duration(minutes: 60),
      position: const Duration(minutes: 10),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the column enters a player-only layout: no navigation', (
    tester,
  ) async {
    await pump(tester, 1300);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(NowPlayingColumn), matching: enter),
    );
    await tester.pumpAndSettle();
    expect(view, findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar')), findsNothing);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NowPlayingColumn), findsNothing);
    expect(find.text('Home'), findsNothing);
    expect(find.text('Pilot'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-ring')), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(exit, findsOneWidget);
  });

  testWidgets('controls drive the player', (tester) async {
    final player = await pump(tester, 1300);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.playerPause));
    await tester.pumpAndSettle();
    expect(player.pauseCalls, 1);
    await tester.tap(find.byTooltip(l10n.playerPlay));
    await tester.pumpAndSettle();
    expect(player.resumeCalls, 1);
    await tester.tap(find.byTooltip(l10n.playerForward(30)));
    await tester.pumpAndSettle();
    expect(player.seekCalls.last, const Duration(minutes: 10, seconds: 30));
    await tester.tap(find.byTooltip(l10n.playerBack(15)));
    await tester.pumpAndSettle();
    expect(player.seekCalls.last, const Duration(minutes: 10, seconds: 15));
  });

  testWidgets('Expand returns to the destination with its stack intact', (
    tester,
  ) async {
    await pump(tester, 1300, tab: ShellTab.library);
    await tester.tap(find.text('Alpha').last);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsOneWidget);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsNothing);
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    expect(find.byType(NowPlayingColumn), findsOneWidget);
  });

  testWidgets('Escape leaves the mode', (tester) async {
    await pump(tester, 1300);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    expect(find.byType(NowPlayingColumn), findsOneWidget);
  });

  testWidgets('system back leaves the mode, not the app', (tester) async {
    await pump(tester, 1300);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    expect(find.byType(NowPlayingColumn), findsOneWidget);
  });

  testWidgets('unloading the player exits the mode', (tester) async {
    final player = await pump(tester, 1300);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    player.emit(PlaybackState.idle);
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    // Loading again does not bring the mode back.
    await load(tester, player);
    expect(view, findsNothing);
    expect(find.byType(NowPlayingColumn), findsOneWidget);
  });

  for (final (w, h) in [(320.0, 320.0), (400.0, 700.0), (1300.0, 900.0)]) {
    testWidgets('fits a ${w}x$h window without overflow', (tester) async {
      await pump(tester, 1300);
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = Size(w, h);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(view, findsOneWidget);
      expect(find.byTooltip(l10n.playerPause), findsOneWidget);
      expect(exit, findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });
  }

  testWidgets('full screen: exit at the window corner, one centred player', (
    tester,
  ) async {
    await pump(tester, 1300);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1366, 1024);
    await tester.pumpAndSettle();
    final window = tester.getRect(view);
    final exitRect = tester.getRect(exit);
    // The exit button sits in the window's top-end corner.
    expect(window.right - exitRect.right, lessThan(24));
    expect(exitRect.top - window.top, lessThan(64));
    // The ring grows with the room, and the controls follow it closely.
    final ring = tester.getRect(find.byType(PlayerCover));
    expect(ring.width, greaterThanOrEqualTo(380));
    final pause = tester.getRect(find.byTooltip(l10n.playerPause));
    expect(pause.top - ring.bottom, lessThan(260));
    // Centred vertically as one block.
    final above = ring.top - window.top;
    final below = window.bottom - pause.bottom;
    expect((above - below).abs(), lessThan(80));
  });

  group('top row (S6)', () {
    const mac = macServices;

    Future<void> openAt(
      WidgetTester tester,
      PlatformServices services, {
      FakeDesktopWindow? window,
    }) async {
      await pump(
        tester,
        1300,
        overrides: [
          platformServicesProvider.overrideWithValue(services),
          desktopWindowProvider.overrideWithValue(
            window ?? FakeDesktopWindow(),
          ),
        ],
      );
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(360, 480);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    testWidgets('macOS: the buttons share the traffic lights\' row, clear of '
        'them, and the ring takes the room', (tester) async {
      await openAt(tester, mac);
      final buttons = [
        exit,
        find.byTooltip(l10n.bookmarkAdd),
        find.byTooltip(l10n.shellPlayerOnlyKeepOnTop),
      ];
      for (final b in buttons) {
        final rect = tester.getRect(b);
        // The title bar row is 52 dp: its centre is y = 26.
        expect(rect.center.dy, closeTo(shellTopBarHeight / 2, 1));
        expect(
          rect.left,
          greaterThanOrEqualTo(shellTopBarLeadingInset),
          reason: 'clear of the traffic lights',
        );
      }
      final ring = tester.getRect(find.byType(PlayerCover));
      expect(ring.top, greaterThanOrEqualTo(shellTopBarHeight));
      // 480 - 52 (row) - 218 (controls and secondary row).
      expect(ring.width, closeTo(210, 2));
      final row = tester.getRect(find.byTooltip(l10n.playerSpeed));
      expect(480 - row.bottom, lessThanOrEqualTo(8));
    });

    for (final csd in [false, true]) {
      testWidgets('${csd ? 'Linux' : 'Windows'}: the row stays at the very '
          'top, with no empty band', (tester) async {
        await openAt(
          tester,
          PlatformServices(
            nativeAudioEngine: false,
            androidEffects: false,
            backgroundRefresh: false,
            quickActions: false,
            appIntents: false,
            windowControls: false,
            homeWidget: false,
            desktopWindow: true,
            menuBar: false,
            unifiedTitleBar: false,
            onDeviceTranscription: false,
            clientDecorations: csd,
          ),
        );
        final window = tester.getRect(view);
        final e = tester.getRect(exit);
        expect(e.top - window.top, lessThanOrEqualTo(4));
        final ring = tester.getRect(find.byType(PlayerCover));
        expect(ring.top - e.bottom, lessThanOrEqualTo(4));
        expect(e.overlaps(ring), isFalse);
      });
    }

    testWidgets('the empty part of the row still drags the window; the '
        'buttons still click', (tester) async {
      final window = FakeDesktopWindow();
      await openAt(tester, mac, window: window);
      // Empty part of the row, between the traffic lights and the buttons.
      await tester.dragFrom(const Offset(100, 26), const Offset(20, 0));
      expect(window.calls, contains('startDrag'));
      await tester.tap(exit);
      await tester.pumpAndSettle();
      expect(view, findsNothing);
    });
  });

  group('fills its window', () {
    Future<void> openAt(WidgetTester tester, Size size) async {
      await pump(tester, 1300);
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    for (final size in [const Size(360, 480), const Size(360, 600)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: no dead band '
          'under the bottom row, the top buttons clear the ring', (
        tester,
      ) async {
        await openAt(tester, size);
        final window = tester.getRect(view);
        final row = tester.getRect(find.byTooltip(l10n.playerSpeed));
        // The bottom row is the window's last element: at most 8 dp
        // (rounding, text metrics) of free room under it.
        expect(window.bottom - row.bottom, lessThanOrEqualTo(8));
        final ring = tester.getRect(find.byType(PlayerCover));
        expect(ring.width, greaterThanOrEqualTo(PlayerOnlyView.minRing));
        for (final button in [
          exit,
          find.byTooltip(l10n.bookmarkAdd),
          find.byTooltip(l10n.shellPlayerOnlyKeepOnTop),
        ]) {
          if (button.evaluate().isEmpty) continue;
          expect(
            tester.getRect(button).overlaps(ring),
            isFalse,
            reason: 'top button over the ring',
          );
        }
      });
    }

    testWidgets('the height constants are the real heights', (tester) async {
      await openAt(tester, const Size(400, 700));
      final ring = tester.getRect(find.byType(PlayerCover));
      final row = tester.getRect(find.byTooltip(l10n.playerSpeed));
      expect(
        row.bottom - ring.bottom,
        closeTo(
          PlayerOnlyView.controlsHeight + PlayerOnlyView.secondaryHeight,
          2,
        ),
      );
      // No ring and no secondary row: the transport ends the block, and the
      // block (gap included) is the controls' height.
      tester.view.physicalSize = const Size(400, 200);
      await tester.pumpAndSettle();
      expect(find.byTooltip(l10n.playerSpeed), findsNothing);
      expect(find.byType(PlayerCover), findsNothing);
      final transport = find.ancestor(
        of: find.byTooltip(l10n.playerPause),
        matching: find.byType(Row),
      );
      final top = tester.getRect(find.text('Pilot')).top;
      expect(
        tester.getRect(transport.first).bottom - top,
        closeTo(PlayerOnlyView.controlsHeight - BhcSpacing.md, 3),
      );
    });
  });

  group('shrinking (S8): the ring drops first, then the secondary row', () {
    Future<void> openAt(WidgetTester tester, Size size) async {
      await pump(
        tester,
        1300,
        overrides: [
          platformServicesProvider.overrideWithValue(macServices),
          desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
        ],
      );
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    void expectCore() {
      expect(find.byTooltip(l10n.playerPause), findsOneWidget);
      expect(find.byTooltip(l10n.playerBack(15)), findsOneWidget);
      expect(find.byType(PlayerSeekBar), findsOneWidget);
      expect(find.text('Pilot'), findsWidgets);
      expect(exit, findsOneWidget);
    }

    testWidgets('the player-only minimum shows title, seek and transport', (
      tester,
    ) async {
      await openAt(
        tester,
        const Size(
          PlayerOnlyView.minWindowWidth,
          PlayerOnlyView.minWindowHeight,
        ),
      );
      expect(find.byType(PlayerCover), findsNothing);
      expect(find.byTooltip(l10n.playerSpeed), findsNothing);
      expect(find.byKey(const ValueKey('player-more')), findsNothing);
      expectCore();
      final window = tester.getRect(view);
      final transport = tester.getRect(find.byTooltip(l10n.playerPause));
      expect(transport.bottom, lessThanOrEqualTo(window.bottom));
    });

    testWidgets('a height where the ring would be under minRing: no ring, '
        'the secondary row stays with the more button', (tester) async {
      // Under the row: 288 = 160 + 58 + 70, the ring would be 70 < 72.
      await openAt(tester, const Size(360, 52 + 288));
      expect(find.byType(PlayerCover), findsNothing);
      expect(find.byTooltip(l10n.playerSpeed), findsOneWidget);
      expect(find.byKey(const ValueKey('player-more')), findsOneWidget);
      expectCore();
    });

    testWidgets('just below the secondary row: it drops, the core stays', (
      tester,
    ) async {
      await openAt(tester, const Size(360, 52 + 217));
      expect(find.byType(PlayerCover), findsNothing);
      expect(find.byTooltip(l10n.playerSpeed), findsNothing);
      expectCore();
    });

    testWidgets('a tall window: ring and secondary row', (tester) async {
      await openAt(tester, const Size(360, 52 + 290));
      expect(find.byType(PlayerCover), findsOneWidget);
      expect(
        tester.getRect(find.byType(PlayerCover)).width,
        greaterThanOrEqualTo(PlayerOnlyView.minRing),
      );
      expect(find.byKey(const ValueKey('player-more')), findsOneWidget);
      expectCore();
    });

    testWidgets('no overflow at any height down to the minimum', (
      tester,
    ) async {
      await openAt(tester, const Size(320, 700));
      for (var h = 700.0; h >= PlayerOnlyView.minWindowHeight; h -= 7) {
        tester.view.physicalSize = Size(320, h);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'at 320x$h');
        expectCore();
      }
    });
  });

  testWidgets('the full player offers the mode from medium windows', (
    tester,
  ) async {
    await pump(tester, 700);
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
      rootNavigator: true,
    ).push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(view, findsOneWidget);
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(view, findsNothing);
  });

  testWidgets('the full player hides the entry on compact windows', (
    tester,
  ) async {
    await pump(tester, 599);
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
      rootNavigator: true,
    ).push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(enter, findsNothing);
  });

  group('full controls', () {
    testWidgets('episode skips, speed, sleep timer and bookmark at 1366x1024', (
      tester,
    ) async {
      final bookmarks = FakeBookmarkRepository();
      await pump(tester, 1300, bookmarks: bookmarks);
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1366, 1024);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip(l10n.playerRestartEpisode), findsOneWidget);
      expect(find.byTooltip(l10n.playerNextEpisode), findsOneWidget);
      expect(find.byTooltip(l10n.playerSpeed), findsOneWidget);
      expect(find.byTooltip(l10n.playerSleepTimer), findsOneWidget);
      // Not here: the archive menu, the queue, the effects chip.
      expect(find.byTooltip(l10n.queueOpen), findsNothing);
      expect(find.byTooltip(l10n.moreOptions), findsNothing);

      await tester.tap(find.byTooltip(l10n.playerSpeed));
      await tester.pumpAndSettle();
      expect(find.byType(SpeedSheet), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(SpeedSheet), findsNothing);

      await tester.tap(find.byTooltip(l10n.bookmarkAdd));
      await tester.pumpAndSettle();
      final saved = bookmarks.current.single;
      expect(saved.guid, alpha.episodes.single.guid);
      expect(saved.position, const Duration(minutes: 10));
      expect(find.text(l10n.bookmarkAddNote), findsOneWidget);
      // The bookmark sits next to the exit button, top-end.
      final b = tester.getRect(find.byTooltip(l10n.bookmarkAdd));
      final e = tester.getRect(exit);
      expect(b.right, lessThanOrEqualTo(e.left + 1));
      expect((b.top - e.top).abs(), lessThan(1));
    });

    testWidgets('320x320: no overflow, transport stays, no ring', (
      tester,
    ) async {
      await pump(tester, 1300);
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 320);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip(l10n.playerPause), findsOneWidget);
      expect(find.byTooltip(l10n.playerBack(15)), findsOneWidget);
      expect(find.byType(PlayerCover), findsNothing);
      expect(find.byTooltip(l10n.playerSpeed), findsOneWidget);
      expect(exit, findsOneWidget);
    });

    testWidgets('a tall narrow window keeps the secondary row', (tester) async {
      await pump(tester, 1300);
      await tester.tap(enter);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(400, 700);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip(l10n.playerSpeed), findsOneWidget);
    });
  });

  testWidgets('the transcript opens from player-only mode when the episode '
      'has one, and is absent otherwise', (tester) async {
    final player = await pump(tester, 1300);
    await tester.tap(enter);
    await tester.pumpAndSettle();
    expect(view, findsOneWidget);
    final button = find.byKey(const ValueKey('player-only-transcript'));
    expect(button, findsNothing);

    final withTranscript = Episode(
      guid: 'T',
      title: 'With transcript',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/t.mp3')),
      transcripts: [
        TranscriptRef(
          url: Uri.parse('https://example.com/t.vtt'),
          mimeType: 'text/vtt',
        ),
      ],
    );
    player.emit(
      PlaybackState(
        podcast: alpha,
        episode: withTranscript,
        playing: true,
        duration: const Duration(minutes: 60),
        position: const Duration(minutes: 10),
      ),
    );
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    expect(find.byTooltip(l10n.playerTranscript), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
