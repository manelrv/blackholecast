import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/queue/queue_now_playing.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Finder barLabel(String text) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(text));

final alpha = podcastOf(
  'Alpha',
  episodes: [episodeOf('Pilot', duration: const Duration(minutes: 30))],
);

void main() {
  testWidgets('the bar has the five destinations, Home selected at start', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository(), tab: ShellTab.home);
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    for (final label in [
      l10n.navHome,
      l10n.navLibrary,
      l10n.queueTitle,
      l10n.navSearch,
      l10n.navYou,
    ]) {
      expect(barLabel(label), findsOneWidget);
    }
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      ShellTab.home.index,
    );
    expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-title')), findsNothing);
  });

  testWidgets('labels follow the locale (es, ca)', (tester) async {
    for (final locale in ['es', 'ca']) {
      final t = lookupAppLocalizations(Locale(locale));
      await pumpApp(tester, FakePodcastRepository(), locale: locale);
      for (final label in [
        t.navHome,
        t.navLibrary,
        t.queueTitle,
        t.navSearch,
        t.navYou,
      ]) {
        expect(barLabel(label), findsOneWidget);
      }
    }
  });

  testWidgets('each destination shows its screen', (tester) async {
    await pumpApp(tester, FakePodcastRepository());
    await openTab(tester, ShellTab.upNext);
    expect(find.byType(QueueScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(QueueScreen),
        matching: find.text(l10n.queueTitle),
      ),
      findsOneWidget,
    );
    await openTab(tester, ShellTab.search);
    expect(find.byKey(const ValueKey('search-field')), findsOneWidget);
    await openTab(tester, ShellTab.you);
    expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    await openTab(tester, ShellTab.library);
    expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    await openTab(tester, ShellTab.home);
    expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
  });

  testWidgets('switching tabs keeps a pushed route inside its tab', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository([alpha]));
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    expect(find.text('Pilot'), findsOneWidget);

    await openTab(tester, ShellTab.you);
    expect(find.text('Pilot'), findsNothing);
    await openTab(tester, ShellTab.library);
    expect(find.text('Pilot'), findsOneWidget);
    expect(find.byKey(const ValueKey('library-title')), findsNothing);

    // Back pops inside the tab, to the library root.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
  });

  testWidgets('tapping the current tab returns to its root', (tester) async {
    await pumpApp(tester, FakePodcastRepository([alpha]));
    await tester.tap(libraryPodcast('Alpha'));
    await tester.pumpAndSettle();
    await openTab(tester, ShellTab.library);
    expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
  });

  group('mini player', () {
    Future<FakeEpisodePlayer> playing(WidgetTester tester) async {
      final player = FakeEpisodePlayer();
      await pumpApp(tester, FakePodcastRepository([alpha]), player: player);
      player.emit(
        PlaybackState(
          podcast: alpha,
          episode: alpha.episodes.single,
          playing: true,
          duration: alpha.episodes.single.duration,
        ),
      );
      await tester.pumpAndSettle();
      return player;
    }

    testWidgets('is hidden while nothing is loaded', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      expect(find.text('Pilot'), findsNothing);
    });

    testWidgets('shows once, above the bar, on every tab but Up Next', (
      tester,
    ) async {
      await playing(tester);
      for (final tab in ShellTab.values.where((t) => t != ShellTab.upNext)) {
        await openTab(tester, tab);
        final mini = find.byType(MiniPlayer);
        expect(mini, findsOneWidget);
        expect(
          find.descendant(of: mini, matching: find.text('Pilot')),
          findsOneWidget,
        );
        expect(
          tester.getBottomLeft(mini).dy,
          tester.getTopLeft(find.byType(NavigationBar)).dy,
        );
      }
    });

    testWidgets(
      'is hidden on the Up Next root, which has the Now playing card',
      (tester) async {
        await playing(tester);
        await openTab(tester, ShellTab.upNext);
        expect(find.byType(QueueNowPlaying), findsOneWidget);
        expect(find.byType(MiniPlayer), findsNothing);
        await openTab(tester, ShellTab.library);
        expect(find.byType(MiniPlayer), findsOneWidget);
      },
    );

    testWidgets('is back on a route pushed inside Up Next', (tester) async {
      await playing(tester);
      await openTab(tester, ShellTab.upNext);
      Navigator.of(tester.element(find.byType(QueueScreen))).push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Inner'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Inner'), findsOneWidget);
      expect(find.byType(MiniPlayer), findsOneWidget);
      Navigator.of(tester.element(find.text('Inner'))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayer), findsNothing);
    });

    Future<Podcast> playingPrefixed(WidgetTester tester) async {
      final show = podcastOf(
        'Alpha',
        episodes: [episodeOf('Alpha - Tom &amp; Jerry')],
      );
      final player = FakeEpisodePlayer();
      await pumpApp(tester, FakePodcastRepository([show]), player: player);
      player.emit(
        PlaybackState(
          podcast: show,
          episode: show.episodes.single,
          playing: true,
        ),
      );
      await tester.pumpAndSettle();
      return show;
    }

    testWidgets('title drops the podcast prefix and decodes entities', (
      tester,
    ) async {
      await playingPrefixed(tester);
      expect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Tom & Jerry'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the player screen title does the same', (tester) async {
      await playingPrefixed(tester);
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(PlayerScreen),
          matching: find.text('Tom & Jerry'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('does not double up on a screen pushed in a tab', (
      tester,
    ) async {
      await playing(tester);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayer), findsOneWidget);
    });
  });

  group('Android back', () {
    var exited = false;

    setUp(() {
      exited = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemNavigator.pop') exited = true;
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('pops inside the tab first', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      await openTab(tester, ShellTab.you);
      await tester.tap(find.widgetWithText(ListTile, l10n.settingsTitle));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
      expect(exited, isFalse);
    });

    testWidgets('at a tab root goes to Home, then exits from Home', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository());
      await openTab(tester, ShellTab.you);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        ShellTab.home.index,
      );
      expect(exited, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exited, isTrue);
    });

    testWidgets('the Home root exits at once when the app starts on it', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository(), tab: ShellTab.home);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exited, isTrue);
    });

    testWidgets('a pushed route in Library pops before exiting', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      expect(exited, isFalse);
    });
  });
}
