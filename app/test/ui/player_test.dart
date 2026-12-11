import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final podcast = podcastOf(
  'Alpha',
  episodes: [episodeOf('Pilot', duration: const Duration(minutes: 10))],
);
final episode = podcast.episodes.single;

Future<FakeEpisodePlayer> openLibrary(WidgetTester tester) async {
  final player = FakeEpisodePlayer();
  await pumpApp(tester, FakePodcastRepository([podcast]), player: player);
  return player;
}

Future<FakeEpisodePlayer> openPodcast(WidgetTester tester) async {
  final player = await openLibrary(tester);
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  return player;
}

Future<void> tapEpisode(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('play-Pilot')));
  await tester.pumpAndSettle();
}

PlaybackState playingAt(Duration position) => PlaybackState(
  podcast: podcast,
  episode: episode,
  playing: true,
  position: position,
  duration: episode.duration,
);

Future<FakeEpisodePlayer> openPlayerScreen(
  WidgetTester tester, {
  Duration position = Duration.zero,
}) async {
  final player = await openPodcast(tester);
  player.emit(playingAt(position));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
  return player;
}

/// The podcast is open on the current tab, under the shell's bar and mini
/// player, and the full player is gone.
void expectPodcastInShell(WidgetTester tester) {
  expect(find.byType(PlayerScreen, skipOffstage: false), findsNothing);
  expect(find.byType(PodcastScreen), findsWidgets);
  expect(find.byType(MiniPlayer), findsOneWidget);
  expect(find.byType(NavigationBar), findsOneWidget);
  final bar = tester.getRect(find.byType(NavigationBar));
  expect(
    tester.getRect(find.byType(PodcastScreen).last).bottom,
    lessThanOrEqualTo(bar.top),
  );
}

Finder inMini(Finder f) =>
    find.descendant(of: find.byType(MiniPlayer), matching: f);

void main() {
  group('large windows', () {
    Future<void> openAt(WidgetTester tester, Size size) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 900);
      addTearDown(tester.view.reset);
      // The mini player (a compact window) opens the screen; then resize.
      await openPlayerScreen(tester);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    testWidgets('1920x1040: cover, title and controls are one centred block, '
        'with a margin under the bottom row', (tester) async {
      await openAt(tester, const Size(1920, 1040));
      final screen = tester.getRect(find.byType(PlayerScreen));
      final ring = tester.getRect(find.byKey(const ValueKey('player-ring')));
      final title = tester.getRect(find.text('Pilot'));
      final row = tester.getRect(find.byTooltip(l10n.playerSpeed));
      expect(title.top - ring.bottom, lessThanOrEqualTo(32));
      expect(ring.width, greaterThan(296));
      expect(ring.width, lessThanOrEqualTo(PlayerScreen.maxRing));
      expect(screen.bottom - row.bottom, greaterThanOrEqualTo(24));
      // Centred in the body (under the app bar).
      final body = screen.top + kToolbarHeight;
      final above = ring.top - body;
      final below = screen.bottom - row.bottom;
      expect((above - below).abs(), lessThan(32));
    });

    testWidgets('a phone keeps its layout: the ring in the free room, the '
        'controls at the bottom', (tester) async {
      await openAt(tester, const Size(390, 844));
      final screen = tester.getRect(find.byType(PlayerScreen));
      final ring = tester.getRect(find.byKey(const ValueKey('player-ring')));
      final row = tester.getRect(find.byTooltip(l10n.playerSpeed));
      expect(ring.width, 296);
      expect(screen.bottom - row.bottom, lessThan(8));
      final title = tester.getRect(find.text('Pilot'));
      expect(title.top - ring.bottom, greaterThan(40));
    });
  });

  testWidgets('a long press and a right-click on the mini player open the '
      'episode actions', (tester) async {
    final player = await openLibrary(tester);
    player.emit(playingAt(Duration.zero));
    await tester.pumpAndSettle();
    for (final secondary in [false, true]) {
      if (secondary) {
        await tester.tap(find.byType(MiniPlayer), buttons: kSecondaryButton);
      } else {
        await tester.longPress(find.byType(MiniPlayer));
      }
      await tester.pumpAndSettle();
      // The episode that plays cannot be queued.
      for (final label in [
        l10n.episodeDownload,
        l10n.episodeMenuMarkPlayed,
        l10n.episodeMenuDetails,
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$secondary $label');
      }
      expect(find.text(l10n.episodeMenuPlayNext), findsNothing);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
    }
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets('tapping an episode plays it with its podcast', (tester) async {
    final player = await openPodcast(tester);
    await tapEpisode(tester);

    expect(player.playCalls, hasLength(1));
    expect(player.playCalls.single.$1.title, 'Alpha');
    expect(player.playCalls.single.$2.title, 'Pilot');
  });

  testWidgets('mini player is hidden while idle', (tester) async {
    await openLibrary(tester);
    expect(find.byTooltip(l10n.playerPause), findsNothing);
    expect(find.byTooltip(l10n.playerPlay), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byTooltip(l10n.playerPlay), findsNothing);
  });

  testWidgets('mini player appears on the podcast screen after play', (
    tester,
  ) async {
    await openPodcast(tester);
    await tapEpisode(tester);

    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.byTooltip(l10n.playerPause), findsOneWidget);
    expect(inMini(find.text('Pilot')), findsOneWidget);
  });

  testWidgets('mini player appears on the library with both titles', (
    tester,
  ) async {
    final player = await openLibrary(tester);
    player.emit(playingAt(Duration.zero));
    await tester.pumpAndSettle();

    expect(inMini(find.text('Pilot')), findsOneWidget);
    expect(inMini(find.text('Alpha')), findsOneWidget);
  });

  testWidgets('play/pause button pauses then resumes', (tester) async {
    final player = await openLibrary(tester);
    player.emit(playingAt(Duration.zero));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.playerPause));
    await tester.pumpAndSettle();
    expect(player.pauseCalls, 1);
    expect(player.resumeCalls, 0);

    await tester.tap(find.byTooltip(l10n.playerPlay));
    await tester.pumpAndSettle();
    expect(player.resumeCalls, 1);
    expect(player.pauseCalls, 1);
  });

  testWidgets('mini player shows a loading indicator while loading', (
    tester,
  ) async {
    final player = await openLibrary(tester);
    player.emit(playingAt(Duration.zero).copyWith(loading: true));
    await tester.pump();
    await tester.pump();
    await tester.pump(PlayPauseButton.spinnerDelay);

    expect(inMini(find.byType(CircularProgressIndicator)), findsOneWidget);
    expect(find.byTooltip(l10n.playerPause), findsNothing);

    player.emit(playingAt(Duration.zero));
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('mini player shows progress', (tester) async {
    final player = await openLibrary(tester);
    player.emit(playingAt(const Duration(minutes: 5)));
    await tester.pumpAndSettle();

    final bar = tester.widget<LinearProgressIndicator>(
      inMini(find.byType(LinearProgressIndicator)),
    );
    expect(bar.value, 0.5);
  });

  testWidgets('mini player opens the player screen', (tester) async {
    await openPlayerScreen(tester);

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('10:00'), findsOneWidget);
  });

  testWidgets('the podcast name opens the podcast page', (tester) async {
    final handle = tester.ensureSemantics();
    await openPlayerScreen(tester);
    final name = find.byKey(const ValueKey('player-podcast'));
    expect(name, findsOneWidget);
    expect(
      find.descendant(of: name, matching: find.text('Alpha')),
      findsOneWidget,
    );
    expect(tester.getSize(name).height, greaterThanOrEqualTo(48));
    expect(
      find.bySemanticsLabel(l10n.episodeDetailOpenPodcast('Alpha')),
      findsOneWidget,
    );
    expect(find.byType(PodcastScreen), findsNothing);

    await tester.tap(name);
    await tester.pumpAndSettle();
    expectPodcastInShell(tester);
    // The user's place is kept: the podcast page that was open on Library
    // stays under the new one (the close is not taken as a Back).
    expect(find.byType(PodcastScreen, skipOffstage: false), findsNWidgets(2));
    handle.dispose();
  });

  testWidgets('the podcast name from the player opened on a tab (episode '
      'detail Play) also lands in the shell', (tester) async {
    await openPodcast(tester);
    await tester.longPress(find.widgetWithText(ListTile, 'Pilot'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.episodeMenuDetails));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('episode-detail-play')));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('player-podcast')));
    await tester.pumpAndSettle();
    expectPodcastInShell(tester);
  });

  testWidgets('player screen play/pause toggles', (tester) async {
    final player = await openPlayerScreen(tester);
    await tester.tap(find.byTooltip(l10n.playerPause));
    await tester.pumpAndSettle();
    expect(player.pauseCalls, 1);
    await tester.tap(find.byTooltip(l10n.playerPlay));
    await tester.pumpAndSettle();
    expect(player.resumeCalls, 1);
  });

  testWidgets('slider seek calls seek', (tester) async {
    final player = await openPlayerScreen(tester);
    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();

    expect(player.seekCalls, hasLength(1));
    final ms = player.seekCalls.single.inMilliseconds;
    expect(ms, closeTo(const Duration(minutes: 5).inMilliseconds, 10000));
  });

  testWidgets('forward 30 s seeks ahead', (tester) async {
    final player = await openPlayerScreen(
      tester,
      position: const Duration(minutes: 1),
    );
    await tester.tap(find.byTooltip(l10n.playerForward(30)));
    await tester.pumpAndSettle();
    expect(player.seekCalls, [const Duration(minutes: 1, seconds: 30)]);
  });

  testWidgets('back 15 s seeks back', (tester) async {
    final player = await openPlayerScreen(
      tester,
      position: const Duration(minutes: 1),
    );
    await tester.tap(find.byTooltip(l10n.playerBack(15)));
    await tester.pumpAndSettle();
    expect(player.seekCalls, [const Duration(seconds: 45)]);
  });

  testWidgets('back 15 s near the start clamps to 0', (tester) async {
    final player = await openPlayerScreen(
      tester,
      position: const Duration(seconds: 5),
    );
    await tester.tap(find.byTooltip(l10n.playerBack(15)));
    await tester.pumpAndSettle();
    expect(player.seekCalls, [Duration.zero]);
  });

  testWidgets('forward 30 s near the end clamps to the duration', (
    tester,
  ) async {
    final player = await openPlayerScreen(
      tester,
      position: const Duration(minutes: 9, seconds: 50),
    );
    await tester.tap(find.byTooltip(l10n.playerForward(30)));
    await tester.pumpAndSettle();
    expect(player.seekCalls, [const Duration(minutes: 10)]);
  });

  testWidgets('player screen shows loading indicator while loading', (
    tester,
  ) async {
    final player = await openPlayerScreen(tester);
    player.emit(playingAt(Duration.zero).copyWith(loading: true));
    await tester.pump();
    await tester.pump();
    await tester.pump(PlayPauseButton.spinnerDelay);
    expect(
      find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
  });

  testWidgets('error message is shown on the player screen', (tester) async {
    final player = await openPlayerScreen(tester);
    player.emit(
      playingAt(Duration.zero).copyWith(playing: false, error: 'boom'),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.playerError), findsOneWidget);
  });

  testWidgets('error message is shown in the mini player', (tester) async {
    final player = await openLibrary(tester);
    player.emit(
      playingAt(Duration.zero).copyWith(playing: false, error: 'boom'),
    );
    await tester.pumpAndSettle();
    expect(inMini(find.text(l10n.playerError)), findsOneWidget);
  });

  testWidgets('a connect timeout shows its own message in both places', (
    tester,
  ) async {
    final player = await openPlayerScreen(tester);
    player.emit(
      playingAt(Duration.zero)
          .copyWith(playing: false, error: const AudioStartTimeout()),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.playerConnectError), findsOneWidget);
    expect(find.text(l10n.playerError), findsNothing);
  });

  testWidgets('a connect timeout shows its message in the mini player', (
    tester,
  ) async {
    final player = await openLibrary(tester);
    player.emit(
      playingAt(Duration.zero)
          .copyWith(playing: false, error: const AudioStartTimeout()),
    );
    await tester.pumpAndSettle();
    expect(inMini(find.text(l10n.playerConnectError)), findsOneWidget);
  });

  testWidgets('Play after a connect timeout resumes (reloads) on the player '
      'screen', (tester) async {
    final player = await openPlayerScreen(tester);
    player.emit(
      playingAt(Duration.zero)
          .copyWith(playing: false, error: const AudioStartTimeout()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.playerPlay).last);
    await tester.pumpAndSettle();
    expect(player.resumeCalls, 1);
  });

  testWidgets('Play after a connect timeout resumes (reloads) in the mini '
      'player', (tester) async {
    final player = await openLibrary(tester);
    player.emit(
      playingAt(Duration.zero)
          .copyWith(playing: false, error: const AudioStartTimeout()),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byTooltip(l10n.playerPlay),
      ),
    );
    await tester.pumpAndSettle();
    expect(player.resumeCalls, 1);
  });

  test('player strings are translated (es, ca)', () {
    for (final code in ['es', 'ca']) {
      final l = lookupAppLocalizations(Locale(code));
      expect(l.playerPlay, isNot(l10n.playerPlay));
      expect(l.playerError, isNot(l10n.playerError));
      expect(l.playerConnectError, isNot(l10n.playerConnectError));
      expect(l.playerBack(15), isNot(l10n.playerBack(15)));
      expect(l.playerForward(30), isNot(l10n.playerForward(30)));
    }
  });

  group('archive from the episode screen (S24)', () {
    Future<FakeEpisodeStateRepository> openWith(
      WidgetTester tester,
      FakeEpisodeStateRepository states,
    ) async {
      final player = FakeEpisodePlayer();
      await pumpApp(
        tester,
        FakePodcastRepository([podcast]),
        player: player,
        episodeStates: states,
      );
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      player.emit(playingAt(const Duration(minutes: 2)));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      return states;
    }

    testWidgets('the menu archives the playing episode and keeps playing', (
      tester,
    ) async {
      final states = await openWith(tester, FakeEpisodeStateRepository());
      await tester.tap(find.byKey(const ValueKey('player-more')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuUnarchive), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuArchive));
      await tester.pumpAndSettle();
      expect(states.archiveCalls, [(podcast.feedUrl, 'Pilot')]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-more')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuUnarchive), findsOneWidget);
    });

    testWidgets('an archived episode offers Unarchive', (tester) async {
      final states = await openWith(
        tester,
        FakeEpisodeStateRepository({
          (podcast.feedUrl, 'Pilot'): const EpisodeState(archived: true),
        }),
      );
      await tester.tap(find.byKey(const ValueKey('player-more')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuArchive), findsNothing);
      await tester.tap(find.text(l10n.episodeMenuUnarchive));
      await tester.pumpAndSettle();
      expect(states.unarchiveCalls, [(podcast.feedUrl, 'Pilot')]);
    });
  });
}
