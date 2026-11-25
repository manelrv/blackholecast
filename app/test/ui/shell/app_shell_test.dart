import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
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
  testWidgets('the bar has the four destinations, Library selected', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    for (final label in [
      l10n.navLibrary,
      l10n.queueTitle,
      l10n.navSearch,
      l10n.navYou,
    ]) {
      expect(barLabel(label), findsOneWidget);
    }
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
    expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
  });

  testWidgets('labels follow the locale (es, ca)', (tester) async {
    for (final locale in ['es', 'ca']) {
      final t = lookupAppLocalizations(Locale(locale));
      await pumpApp(tester, FakePodcastRepository(), locale: locale);
      for (final label in [t.navLibrary, t.queueTitle, t.navSearch, t.navYou]) {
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
    expect(
      find.widgetWithText(TextField, l10n.searchOrPasteUrl),
      findsOneWidget,
    );
    await openTab(tester, ShellTab.you);
    expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    await openTab(tester, ShellTab.library);
    expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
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

    testWidgets('shows once, above the bar, on every tab', (tester) async {
      await playing(tester);
      for (final tab in ShellTab.values) {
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

    testWidgets('at a tab root goes to Library, then exits', (tester) async {
      await pumpApp(tester, FakePodcastRepository());
      await openTab(tester, ShellTab.you);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      expect(exited, isFalse);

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
