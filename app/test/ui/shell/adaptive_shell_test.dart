import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/screen_preferences.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/library/folder_screen.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_folder_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
final bravo = podcastOf('Bravo', episodes: [episodeOf('Opener')]);
final humor = Folder(
  id: '11111111-1111-4111-8111-111111111111',
  name: 'Humor',
  colour: SmartListColour.sky,
  icon: FolderIcon.comedy,
  position: 0,
);

void size(WidgetTester tester, double width, [double height = 900]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

FakeFolderRepository withFolder() => FakeFolderRepository(
  folders: [humor],
  memberships: {alpha.feedUrl.toString(): humor.id},
);

Future<void> pump(
  WidgetTester tester,
  double width, {
  FakeFolderRepository? folders,
  InMemoryScreenPreferences? prefs,
  ShellTab tab = ShellTab.home,
  FakeEpisodePlayer? player,
}) async {
  size(tester, width);
  await pumpApp(
    tester,
    FakePodcastRepository([alpha, bravo]),
    folders: folders ?? withFolder(),
    tab: tab,
    player: player,
    overrides: [
      if (prefs != null)
        screenPreferencesRepositoryProvider.overrideWithValue(prefs),
    ],
  );
}

final sidebar = find.byKey(const ValueKey('sidebar'));
final rail = find.byType(NavigationRail);
final bar = find.byType(NavigationBar);
final collapse = find.byKey(const ValueKey('sidebar-collapse'));
final expand = find.byKey(const ValueKey('rail-expand'));

void main() {
  group('navigation per size class', () {
    testWidgets('compact: the bottom bar only', (tester) async {
      await pump(tester, 599);
      expect(bar, findsOneWidget);
      expect(rail, findsNothing);
      expect(sidebar, findsNothing);
    });

    testWidgets('medium: the rail with the five destinations, no toggle', (
      tester,
    ) async {
      await pump(tester, 600);
      expect(rail, findsOneWidget);
      expect(bar, findsNothing);
      expect(sidebar, findsNothing);
      expect(expand, findsNothing);
      expect(collapse, findsNothing);
      final destinations = tester.widget<NavigationRail>(rail).destinations;
      expect(destinations.length, 5);
      for (final label in [
        l10n.navHome,
        l10n.navLibrary,
        l10n.queueTitle,
        l10n.navSearch,
        l10n.navYou,
      ]) {
        expect(
          find.descendant(of: rail, matching: find.text(label)),
          findsOneWidget,
        );
      }
    });

    testWidgets('expanded: the sidebar', (tester) async {
      await pump(tester, 840);
      expect(sidebar, findsOneWidget);
      expect(tester.getSize(sidebar).width, 232);
      expect(rail, findsNothing);
      expect(bar, findsNothing);
      expect(collapse, findsOneWidget);
    });

    testWidgets('large: the sidebar', (tester) async {
      await pump(tester, 1300);
      expect(sidebar, findsOneWidget);
      expect(rail, findsNothing);
      expect(bar, findsNothing);
    });

    testWidgets('the sidebar has the five destinations and follows es', (
      tester,
    ) async {
      size(tester, 1000);
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        locale: 'es',
        tab: ShellTab.home,
      );
      final t = lookupAppLocalizations(const Locale('es'));
      for (final label in [
        t.navHome,
        t.navLibrary,
        t.queueTitle,
        t.navSearch,
        t.navYou,
        t.shellSidebarFolders,
        t.shellSidebarAll,
      ]) {
        expect(
          find.descendant(of: sidebar, matching: find.text(label)),
          findsOneWidget,
        );
      }
    });
  });

  for (final width in [700.0, 1000.0, 1300.0]) {
    testWidgets('switching destinations at $width', (tester) async {
      await pump(tester, width);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
      await openTab(tester, ShellTab.upNext);
      expect(find.text(l10n.queueTitle), findsWidgets);
      await openTab(tester, ShellTab.search);
      expect(find.byKey(const ValueKey('search-field')), findsOneWidget);
      await openTab(tester, ShellTab.you);
      expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
      await openTab(tester, ShellTab.library);
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      await openTab(tester, ShellTab.home);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
    });
  }

  // At 1200 and over the Now Playing column takes its place (T2b).
  testWidgets('the mini player shows below the large size', (tester) async {
    for (final width in [500.0, 700.0, 1000.0, 1199.0]) {
      final player = FakeEpisodePlayer();
      await pump(tester, width, player: player);
      player.emit(
        PlaybackState(
          podcast: alpha,
          episode: alpha.episodes.single,
          playing: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MiniPlayer), findsOneWidget, reason: '$width');
      expect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Pilot'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('sidebar library', () {
    testWidgets('lists folders, loose podcasts and All', (tester) async {
      await pump(tester, 1000);
      expect(
        find.descendant(
          of: sidebar,
          matching: find.text(l10n.shellSidebarFolders),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sidebar, matching: find.text(l10n.shellSidebarAll)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sidebar, matching: find.text('Humor')),
        findsOneWidget,
      );
      // The folder is closed: its podcast shows after the chevron.
      expect(
        find.byKey(ValueKey('sidebar-podcast-${alpha.feedUrl}')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('sidebar-podcast-${bravo.feedUrl}')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(ValueKey('sidebar-folder-toggle-${humor.id}')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('sidebar-podcast-${alpha.feedUrl}')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(ValueKey('sidebar-folder-toggle-${humor.id}')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('sidebar-podcast-${alpha.feedUrl}')),
        findsNothing,
      );
    });

    testWidgets('a loose podcast opens in Library', (tester) async {
      await pump(tester, 1000);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
      await tester.tap(
        find.byKey(ValueKey('sidebar-podcast-${bravo.feedUrl}')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PodcastScreen), findsOneWidget);
      expect(find.text('Opener'), findsOneWidget);
      // Back lands on the Library root, inside the Library destination.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    });

    testWidgets('a podcast in a folder opens in Library too', (tester) async {
      await pump(tester, 1000);
      await tester.tap(
        find.byKey(ValueKey('sidebar-folder-toggle-${humor.id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('sidebar-podcast-${alpha.feedUrl}')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PodcastScreen), findsOneWidget);
      expect(find.text('Pilot'), findsOneWidget);
    });

    testWidgets('a podcast replaces the one already open', (tester) async {
      await pump(tester, 1000);
      await tester.tap(
        find.byKey(ValueKey('sidebar-podcast-${bravo.feedUrl}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('sidebar-folder-toggle-${humor.id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('sidebar-podcast-${alpha.feedUrl}')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pilot'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    });

    testWidgets('a folder opens its screen in Library', (tester) async {
      await pump(tester, 1000);
      await tester.tap(find.byKey(ValueKey('sidebar-folder-${humor.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(FolderScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    });

    testWidgets('All opens the Library with every podcast', (tester) async {
      await pump(tester, 1000);
      await tester.tap(find.byKey(const ValueKey('sidebar-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      // The list view: its search field, and the view button names All.
      expect(find.byKey(const ValueKey('library-search')), findsOneWidget);
      expect(
        find.byTooltip(
          lookupAppLocalizations(const Locale('en')).libraryViewTooltip('All'),
        ),
        findsOneWidget,
      );
    });
  });

  group('collapse to the rail', () {
    testWidgets('collapse and expand toggle, the choice is stored', (
      tester,
    ) async {
      final prefs = InMemoryScreenPreferences();
      await pump(tester, 1000, prefs: prefs);
      await tester.tap(collapse);
      await tester.pumpAndSettle();
      expect(sidebar, findsNothing);
      expect(rail, findsOneWidget);
      expect(prefs.current.sidebarCollapsed, isTrue);
      expect(
        tester.widget<IconButton>(expand).tooltip,
        l10n.shellSidebarExpand,
      );
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(sidebar, findsOneWidget);
      expect(rail, findsNothing);
      expect(prefs.current.sidebarCollapsed, isFalse);
    });

    testWidgets('the choice is remembered across a re-pump', (tester) async {
      final prefs = InMemoryScreenPreferences();
      await pump(tester, 1300, prefs: prefs);
      await tester.tap(collapse);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await pump(tester, 1300, prefs: prefs);
      expect(rail, findsOneWidget);
      expect(sidebar, findsNothing);
      expect(expand, findsOneWidget);
    });

    testWidgets('the collapse tooltip names the action', (tester) async {
      await pump(tester, 1000);
      expect(
        tester.widget<IconButton>(collapse).tooltip,
        l10n.shellSidebarCollapse,
      );
    });

    testWidgets(
      'below expanded it is the rail, with no toggle, whatever was chosen',
      (tester) async {
        final prefs = InMemoryScreenPreferences(
          const ScreenPreferences(sidebarCollapsed: true),
        );
        await pump(tester, 839, prefs: prefs);
        expect(rail, findsOneWidget);
        expect(expand, findsNothing);
        expect(collapse, findsNothing);
      },
    );

    testWidgets('the sidebar and the rail follow the width, both ways', (
      tester,
    ) async {
      final prefs = InMemoryScreenPreferences();
      await pump(tester, 700, prefs: prefs);
      expect(rail, findsOneWidget);
      expect(expand, findsNothing);
      size(tester, 1000);
      await tester.pumpAndSettle();
      expect(sidebar, findsOneWidget);
      size(tester, 700);
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(sidebar, findsNothing);
    });

    testWidgets('the rail at expanded can still switch destinations', (
      tester,
    ) async {
      final prefs = InMemoryScreenPreferences();
      await pump(tester, 1000, prefs: prefs);
      await tester.tap(collapse);
      await tester.pumpAndSettle();
      await openTab(tester, ShellTab.you);
      expect(find.byKey(const ValueKey('you-title')), findsOneWidget);
    });
  });

  group('state across layouts', () {
    testWidgets('a pushed screen survives compact > expanded > compact', (
      tester,
    ) async {
      await pump(tester, 500, tab: ShellTab.library);
      await tester.tap(libraryPodcast('Bravo'));
      await tester.pumpAndSettle();
      expect(find.text('Opener'), findsOneWidget);

      size(tester, 1000);
      await tester.pumpAndSettle();
      expect(sidebar, findsOneWidget);
      expect(find.text('Opener'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-title')), findsNothing);

      size(tester, 700);
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(find.text('Opener'), findsOneWidget);

      size(tester, 500);
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      expect(find.text('Opener'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    });

    testWidgets(
      'each destination keeps its own stack while switching in the sidebar',
      (tester) async {
        await pump(tester, 1000, tab: ShellTab.library);
        await tester.tap(libraryPodcast('Bravo'));
        await tester.pumpAndSettle();
        await openTab(tester, ShellTab.you);
        expect(find.text('Opener'), findsNothing);
        await openTab(tester, ShellTab.library);
        expect(find.text('Opener'), findsOneWidget);
      },
    );

    testWidgets('Android back pops, then goes Home, in the sidebar layout', (
      tester,
    ) async {
      await pump(tester, 1000, tab: ShellTab.library);
      await tester.tap(libraryPodcast('Bravo'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
    });
  });
}
