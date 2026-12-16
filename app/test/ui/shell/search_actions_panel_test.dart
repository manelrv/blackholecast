import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/bookmarks/bookmarks_screen.dart';
import 'package:blackholecast/ui/library/folder_screen.dart';
import 'package:blackholecast/ui/lists/smart_list_screen.dart';
import 'package:blackholecast/ui/player/sleep_timer_sheet.dart';
import 'package:blackholecast/ui/search/search_filter.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_folder_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_recent_searches_repository.dart';
import '../../support/fake_search_service.dart';
import '../../support/fake_smart_list_repository.dart';
import '../../support/pump_app.dart';

const debounce = Duration(milliseconds: 400);

final barField = find.byKey(const ValueKey('top-bar-search'));
final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

const withBar = PlatformServices(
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

final morning = SmartList(
  id: '11111111-1111-4111-8111-111111111111',
  name: 'Morning',
  colour: SmartListColour.sky,
  definition: const SmartListDefinition(),
);
final news = Folder(
  id: 'f-news',
  name: 'Noticias',
  colour: SmartListColour.sky,
  icon: FolderIcon.news,
  position: 0,
);

Future<FakeEpisodePlayer> pump(
  WidgetTester tester, {
  bool loaded = false,
  String locale = 'en',
  List<SmartList>? lists,
  FakeSearchService? service,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1300, 900);
  addTearDown(tester.view.reset);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    locale: locale,
    player: player,
    recentSearches: FakeRecentSearchesRepository(),
    searchService: service ?? FakeSearchService(),
    smartLists: FakeSmartListRepository(lists ?? [morning]),
    folders: FakeFolderRepository(folders: [news]),
    overrides: [
      platformServicesProvider.overrideWithValue(withBar),
      desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
    ],
  );
  if (loaded) {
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
  return player;
}

Future<void> typeInBar(WidgetTester tester, String text) async {
  await tester.tap(barField);
  await tester.enterText(barField, text);
  await tester.pump();
  await tester.pump();
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pumpAndSettle();
}

final actionsGroup = find.byKey(const ValueKey('panel-group-actions'));

void main() {
  testWidgets('"sett" finds Settings first and Enter opens it', (tester) async {
    await pump(tester);
    await typeInBar(tester, 'sett');
    expect(actionsGroup, findsOneWidget);
    expect(find.byKey(const ValueKey('panel-row-0')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('panel-row-0')),
        matching: find.text('Settings'),
      ),
      findsOneWidget,
    );
    // The group comes before the podcasts group's place: first in the panel.
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('search-panel')), findsNothing);
  });

  testWidgets('"ajus" in Spanish opens Settings with a click', (tester) async {
    await pump(tester, locale: 'es');
    await typeInBar(tester, 'ajus');
    await tester.tap(find.byKey(const ValueKey('panel-row-0')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('the keyboard walks actions, then the other rows', (
    tester,
  ) async {
    await pump(tester);
    await typeInBar(tester, 'opml');
    // Import OPML, Export OPML, then "See all results".
    expect(find.byKey(const ValueKey('panel-row-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-row-1')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(
      tester
          .widget<Material>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('panel-row-0')),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color,
      isNot(Colors.transparent),
    );
  });

  testWidgets('the sleep timer shows only with something loaded', (
    tester,
  ) async {
    await pump(tester);
    await typeInBar(tester, 'temporizador');
    expect(actionsGroup, findsNothing);
  });

  testWidgets('the sleep timer action opens its sheet', (tester) async {
    await pump(tester, loaded: true);
    await typeInBar(tester, 'sleep');
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.byType(SleepTimerSheet), findsOneWidget);
  });

  testWidgets('player-only mode starts from the panel', (tester) async {
    await pump(tester, loaded: true);
    await typeInBar(tester, 'player only');
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('player-only')), findsOneWidget);
  });

  testWidgets('a smart list and a folder show by name and open', (
    tester,
  ) async {
    await pump(tester);
    await typeInBar(tester, 'morn');
    expect(find.text('List: Morning'), findsOneWidget);
    await tester.tap(find.text('List: Morning'));
    await tester.pumpAndSettle();
    expect(find.byType(SmartListScreen), findsOneWidget);

    await typeInBar(tester, 'notic');
    expect(find.text('Folder: Noticias'), findsOneWidget);
    await tester.tap(find.text('Folder: Noticias'));
    await tester.pumpAndSettle();
    expect(find.byType(FolderScreen), findsOneWidget);
  });

  testWidgets('a place opens its screen (Bookmarks)', (tester) async {
    await pump(tester);
    await typeInBar(tester, 'marcad');
    await tester.tap(find.byKey(const ValueKey('panel-row-0')));
    await tester.pumpAndSettle();
    expect(find.byType(BookmarksScreen), findsOneWidget);
  });

  testWidgets('accents are ignored: "estadisticas" finds Statistics', (
    tester,
  ) async {
    await pump(tester, locale: 'es');
    await typeInBar(tester, 'estadisticas');
    expect(find.text('Estadísticas'), findsOneWidget);
  });

  testWidgets('at most four actions, before the other groups', (tester) async {
    await pump(
      tester,
      lists: [
        for (var i = 0; i < 7; i++)
          SmartList(
            id: '11111111-1111-4111-8111-11111111111$i',
            name: 'Mix $i',
            colour: SmartListColour.sky,
            definition: const SmartListDefinition(),
          ),
      ],
      service: FakeSearchService(podcasts: [alpha]),
    );
    await typeInBar(tester, 'mix');
    expect(find.textContaining('List: Mix'), findsNWidgets(4));
    expect(
      tester.getTopLeft(actionsGroup).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('panel-group-podcasts')))
            .dy,
      ),
    );
  });

  testWidgets('actions show only under All', (tester) async {
    await pump(tester);
    await typeInBar(tester, 'sett');
    expect(actionsGroup, findsOneWidget);
    for (final filter in ['podcasts', 'episodes', 'radio']) {
      final chip = find.byKey(ValueKey('search-filter-$filter'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(actionsGroup, findsNothing, reason: filter);
    }
    await tester.tap(find.byKey(const ValueKey('search-filter-all')));
    await tester.pumpAndSettle();
    expect(actionsGroup, findsOneWidget);
    expect(SearchFilter.all.showsActions, isTrue);
    expect(SearchFilter.radio.showsActions, isFalse);
  });
}
