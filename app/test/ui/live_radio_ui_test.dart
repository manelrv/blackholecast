import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// What the phone shows for a live station (S4.6): "Live" and the stream's own
/// title instead of progress, and no seek bar, skip buttons, speed, bookmark
/// or episode actions.
void main() {
  const station = RadioStation(
    id: 'uuid-1',
    name: 'Radio Uno',
    streamUrl: 'https://live.test/uno',
  );
  final podcast = podcastOf(
    'Alpha',
    episodes: [episodeOf('Pilot', duration: const Duration(minutes: 40))],
  );
  final pilot = podcast.episodes.single;

  Future<FakeEpisodePlayer> open(
    WidgetTester tester, {
    String locale = 'en',
  }) async {
    final player = FakeEpisodePlayer();
    await pumpApp(
      tester,
      FakePodcastRepository([podcast]),
      player: player,
      locale: locale,
    );
    return player;
  }

  Future<void> playStation(
    WidgetTester tester,
    FakeEpisodePlayer player, {
    String? title,
  }) async {
    await player.playStation(station);
    if (title != null) player.emit(player.state.copyWith(liveTitle: title));
    await tester.pumpAndSettle();
  }

  Future<void> openPlayer(WidgetTester tester) async {
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
  }

  final inPlayer = find.byType(PlayerScreen);
  Finder within(Finder f) => find.descendant(of: inPlayer, matching: f);

  group('mini player', () {
    testWidgets('shows the station and "Live", no progress', (tester) async {
      final player = await open(tester);
      await playStation(tester, player);

      expect(find.text('Radio Uno'), findsOneWidget);
      expect(find.byKey(const ValueKey('live-badge')), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('shows the stream title next to "Live"', (tester) async {
      final player = await open(tester);
      await playStation(tester, player, title: 'Artist - Song');

      expect(find.text('Artist - Song'), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);

      player.emit(player.state.copyWith(clearLiveTitle: true));
      await tester.pumpAndSettle();
      expect(find.text('Artist - Song'), findsNothing);
      expect(find.text('Live'), findsOneWidget);
    });

    testWidgets('says "En directo" in Spanish', (tester) async {
      final es = await open(tester, locale: 'es');
      await playStation(tester, es);
      expect(find.text('En directo'), findsOneWidget);
      expect(find.text('Live'), findsNothing);
    });

    testWidgets('says "En directe" in Catalan', (tester) async {
      final ca = await open(tester, locale: 'ca');
      await playStation(tester, ca);
      expect(find.text('En directe'), findsOneWidget);
    });

    testWidgets('play and pause reach the player', (tester) async {
      final player = await open(tester);
      await playStation(tester, player);

      await tester.tap(find.byTooltip(lookup('en').playerPause));
      await tester.pumpAndSettle();
      expect(player.pauseCalls, 1);
      await tester.tap(find.byTooltip(lookup('en').playerPlay));
      await tester.pumpAndSettle();
      expect(player.resumeCalls, 1);
    });

    testWidgets('the connection error shows once the attempts are used up', (
      tester,
    ) async {
      final player = await open(tester);
      await playStation(tester, player);
      player.emit(
        player.state.copyWith(
          error: const AudioConnectionLost(),
          playing: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(lookup('en').playerConnectionLost), findsOneWidget);
    });

    testWidgets('regression: an episode still shows its progress', (
      tester,
    ) async {
      final player = await open(tester);
      await playStation(tester, player);
      await player.play(podcast, pilot);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('live-badge')), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Alpha'), findsWidgets);
    });
  });

  group('full player', () {
    testWidgets('no seek bar, no skip buttons, no speed, no bookmark', (
      tester,
    ) async {
      final player = await open(tester);
      await playStation(tester, player, title: 'Artist - Song');
      await openPlayer(tester);

      expect(within(find.text('Radio Uno')), findsOneWidget);
      expect(within(find.byKey(const ValueKey('live-badge'))), findsOneWidget);
      expect(
        within(find.byKey(const ValueKey('player-live-title'))),
        findsOneWidget,
      );
      expect(within(find.text('Artist - Song')), findsOneWidget);
      expect(within(find.byType(Slider)), findsNothing);
      expect(find.byTooltip('Back 15 seconds'), findsNothing);
      expect(find.byTooltip('Forward 30 seconds'), findsNothing);
      expect(find.byTooltip(lookup('en').playerRestartEpisode), findsNothing);
      expect(find.byTooltip(lookup('en').playerNextEpisode), findsNothing);
      expect(find.byKey(const ValueKey('player-bookmark')), findsNothing);
      expect(find.byKey(const ValueKey('player-podcast')), findsNothing);
      expect(find.byKey(const ValueKey('player-more')), findsNothing);
      expect(find.byTooltip(lookup('en').playerSpeed), findsNothing);
      expect(find.byKey(const ValueKey('player-effects-chip')), findsNothing);
      expect(find.byTooltip(lookup('en').playerSleepTimer), findsOneWidget);
    });

    testWidgets('without a stream title only "Live" shows', (tester) async {
      final player = await open(tester);
      await playStation(tester, player);
      await openPlayer(tester);

      expect(within(find.byKey(const ValueKey('live-badge'))), findsOneWidget);
      expect(find.byKey(const ValueKey('player-live-title')), findsNothing);
    });

    testWidgets('the title follows the stream', (tester) async {
      final player = await open(tester);
      await playStation(tester, player, title: 'First - One');
      await openPlayer(tester);
      expect(find.text('First - One'), findsOneWidget);

      player.emit(player.state.copyWith(liveTitle: 'Second - Two'));
      await tester.pumpAndSettle();
      expect(find.text('First - One'), findsNothing);
      expect(find.text('Second - Two'), findsOneWidget);
    });

    testWidgets('the sleep timer has no end-of-episode option', (tester) async {
      final player = await open(tester);
      await playStation(tester, player);
      await openPlayer(tester);

      await tester.tap(find.byTooltip(lookup('en').playerSleepTimer));
      await tester.pumpAndSettle();
      expect(find.text(lookup('en').durationMinutes(15)), findsOneWidget);
      expect(find.text(lookup('en').sleepTimerEndOfEpisode), findsNothing);
    });

    testWidgets('regression: an episode has the seek bar and skips again', (
      tester,
    ) async {
      final player = await open(tester);
      await playStation(tester, player);
      await player.play(podcast, pilot);
      player.emit(player.state.copyWith(duration: pilot.duration));
      await tester.pumpAndSettle();
      await openPlayer(tester);

      expect(within(find.byType(Slider)), findsOneWidget);
      expect(find.byTooltip('Back 15 seconds'), findsOneWidget);
      expect(find.byTooltip('Forward 30 seconds'), findsOneWidget);
      expect(find.byKey(const ValueKey('player-bookmark')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-badge')), findsNothing);
      expect(find.byTooltip(lookup('en').playerSpeed), findsOneWidget);
      await tester.tap(find.byTooltip(lookup('en').playerSleepTimer));
      await tester.pumpAndSettle();
      expect(find.text(lookup('en').sleepTimerEndOfEpisode), findsOneWidget);
    });
  });
}

AppLocalizations lookup(String code) => lookupAppLocalizations(Locale(code));
