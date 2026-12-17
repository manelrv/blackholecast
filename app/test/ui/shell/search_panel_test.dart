import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/library/library_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/search/search_filter.dart';
import 'package:blackholecast/ui/search/search_rows.dart';
import 'package:blackholecast/ui/shell/search_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_discover.dart';
import '../../support/fake_discovery_repository.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_recent_searches_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/fake_search_service.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const debounce = Duration(milliseconds: 400);

final panel = find.byKey(const ValueKey('search-panel'));
final barField = find.byKey(const ValueKey('top-bar-search'));
final seeAllRow = find.byKey(const ValueKey('panel-see-all'));
final inScreenField = find.byKey(const ValueKey('search-field'));

final discoverPanel = find.byKey(const ValueKey('discover-panel'));

final alpha = podcastOf(
  'Alpha',
  author: 'Ana',
  episodes: [for (var i = 1; i <= 7; i++) episodeOf('Alpha story $i')],
);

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

FakeSearchService serviceOf({FakeSearchRepository? directory}) =>
    FakeSearchService(
      directory: directory ?? FakeSearchRepository([resultOf('Zeta')]),
      podcasts: [alpha],
      episodes: [for (final e in alpha.episodes) episodeHitOf(alpha, e)],
      bookmarks: [
        BookmarkHit(
          bookmark: Bookmark(
            id: 'b1',
            feedUrl: alpha.feedUrl,
            guid: 'Alpha story 1',
            position: const Duration(minutes: 1),
            note: 'a story note',
            createdAt: DateTime.utc(2026, 11, 20),
          ),
          episodeTitle: 'Alpha story 1',
          podcastTitle: 'Alpha',
        ),
      ],
    );

Future<(FakeSearchService, FakeEpisodePlayer)> pump(
  WidgetTester tester, {
  double width = 1300,
  bool enabled = true,
  FakeSearchService? service,
  ShellTab tab = ShellTab.library,
  DiscoverRepository? discover,
  FakeDiscoveryRepository? discovery,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  final search = service ?? serviceOf();
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: tab,
    player: player,
    recentSearches: FakeRecentSearchesRepository(),
    searchService: search,
    discover: discover,
    discovery: discovery,
    overrides: [
      deviceLanguageProvider.overrideWithValue('es-ES'),
      if (enabled) platformServicesProvider.overrideWithValue(withBar),
      desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
    ],
  );
  return (search, player);
}

/// Types into the bar like a listener: focus, text, then the debounce.
Future<void> typeInBar(WidgetTester tester, String text) async {
  await tester.tap(barField);
  await tester.enterText(barField, text);
  await tester.pump();
  await tester.pump();
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

Future<void> key(
  WidgetTester tester,
  LogicalKeyboardKey k, {
  bool meta = false,
}) async {
  if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(k);
  if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pumpAndSettle();
}

bool highlighted(WidgetTester tester, Finder row) => tester
    .widget<SearchHitRow>(
      find.descendant(
        of: row,
        matching: find.byType(SearchHitRow),
        matchRoot: true,
      ),
    )
    .highlighted;

Finder row(int i) => find.byKey(ValueKey('panel-row-$i'));

String barText(WidgetTester tester) =>
    tester.widget<TextField>(barField).controller!.text;

void main() {
  testWidgets('typing opens the panel under the field and stays on the '
      'current destination', (tester) async {
    final (service, _) = await pump(tester);
    await typeInBar(tester, 'alpha');

    expect(panel, findsOneWidget);
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('search-title')), findsNothing);
    expect(service.calls.map((c) => c.$1).toSet(), {'alpha'});

    final size = tester.getSize(panel);
    expect(size.width, lessThanOrEqualTo(640));
    expect(size.height, lessThanOrEqualTo(900 * 0.7));
    expect(
      tester.getTopLeft(panel).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(barField).dy),
    );
    // The panel is under the field, centred on it.
    expect(
      tester.getCenter(panel).dx,
      closeTo(tester.getCenter(barField).dx, 1),
    );
  });

  testWidgets('the panel shows the groups in order, a few rows each', (
    tester,
  ) async {
    await pump(tester);
    await typeInBar(tester, 'alpha');

    for (final g in ['podcasts', 'episodes', 'bookmarks', 'discover']) {
      expect(find.byKey(ValueKey('panel-group-$g')), findsOneWidget);
    }
    double top(String g) =>
        tester.getTopLeft(find.byKey(ValueKey('panel-group-$g'))).dy;
    expect(top('podcasts'), lessThan(top('discover')));
    expect(top('discover'), lessThan(top('bookmarks')));
    expect(top('bookmarks'), lessThan(top('episodes')));
    // Seven episodes match, the panel shows four.
    expect(
      find.descendant(of: panel, matching: find.textContaining('Alpha story')),
      findsNWidgets(4 + 1),
    ); // four episodes and the bookmark's episode line
    expect(find.descendant(of: panel, matching: find.text('Zeta')), findsOne);
    expect(seeAllRow, findsOneWidget);
    expect(find.text(l10n.searchSeeAllResults), findsOneWidget);
  });

  testWidgets('the local groups show before Discover answers; a Discover '
      'failure keeps them', (tester) async {
    final directory = FakeSearchRepository()
      ..error = const SearchException(SearchErrorKind.network, 'x');
    await pump(tester, service: serviceOf(directory: directory));
    await typeInBar(tester, 'alpha');
    expect(find.byKey(const ValueKey('panel-group-podcasts')), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.text(l10n.searchErrorNetwork)),
      findsOneWidget,
    );
  });

  testWidgets('filters in the panel narrow it and are kept for See all', (
    tester,
  ) async {
    await pump(tester);
    await typeInBar(tester, 'alpha');
    await tester.tap(
      find.descendant(
        of: panel,
        matching: find.byKey(const ValueKey('search-filter-episodes')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('panel-group-podcasts')), findsNothing);
    expect(find.byKey(const ValueKey('panel-group-episodes')), findsOneWidget);

    await tester.tap(seeAllRow);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-title')), findsOneWidget);
    expect(panel, findsNothing);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('search-filter-episodes')),
          )
          .selected,
      isTrue,
    );
    expect(
      find.byKey(ValueKey('search-episode-${alpha.feedUrl}-Alpha story 7')),
      findsOneWidget,
    );
  });

  group('by type (S4.1.2)', () {
    Future<void> choose(WidgetTester tester, String name) async {
      final chip = find.descendant(
        of: panel,
        matching: find.byKey(ValueKey('search-filter-$name')),
      );
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester, String g) =>
        tester.getTopLeft(find.byKey(ValueKey('panel-group-$g'))).dy;

    testWidgets('four chips, no Discover chip', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      for (final name in ['all', 'podcasts', 'episodes', 'radio']) {
        expect(
          find.descendant(
            of: panel,
            matching: find.byKey(ValueKey('search-filter-$name')),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: panel, matching: find.byType(ChoiceChip)),
        findsNWidgets(4),
      );
    });

    testWidgets('Podcasts shows Following then Discover new, titled', (
      tester,
    ) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      await choose(tester, 'podcasts');
      expect(find.byKey(const ValueKey('panel-group-episodes')), findsNothing);
      expect(top(tester, 'podcasts'), lessThan(top(tester, 'discover')));
      expect(find.text(l10n.searchGroupPodcasts), findsOneWidget);
      expect(find.text(l10n.searchGroupDiscover), findsOneWidget);
      expect(find.descendant(of: panel, matching: find.text('Zeta')), findsOne);
    });

    test('the keyboard walk follows the visible order under every filter: '
        'bookmarks belong to All and Episodes', () {
      final results = SearchResults(
        query: 'alpha',
        podcasts: SearchHits([alpha], 1),
        episodes: SearchHits([episodeHitOf(alpha, alpha.episodes.first)], 1),
        bookmarks: SearchHits([
          BookmarkHit(
            bookmark: Bookmark(
              id: 'b',
              feedUrl: alpha.feedUrl,
              guid: 'Alpha story 1',
              position: const Duration(minutes: 1),
              note: 'n',
              createdAt: DateTime.utc(2026, 11, 20),
            ),
          ),
        ], 1),
        discover: SearchHits([resultOf('Zeta')], 1),
        directory: DirectoryStatus.ready,
      );
      Type kind(PanelItem i) => i.runtimeType;
      expect(
        [for (final i in panelItems(results, SearchFilter.podcasts)) kind(i)],
        [PanelPodcast, PanelDiscover, PanelSeeAll],
      );
      expect(
        [for (final i in panelItems(results, SearchFilter.all)) kind(i)],
        [PanelPodcast, PanelDiscover, PanelBookmark, PanelEpisode, PanelSeeAll],
      );
      expect(
        [for (final i in panelItems(results, SearchFilter.episodes)) kind(i)],
        [PanelBookmark, PanelEpisode, PanelSeeAll],
      );
    });

    testWidgets('Podcasts has no bookmarks; Episodes has them before its '
        'episodes', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      await choose(tester, 'podcasts');
      expect(find.byKey(const ValueKey('panel-group-bookmarks')), findsNothing);
      await choose(tester, 'episodes');
      expect(
        find.byKey(const ValueKey('panel-group-bookmarks')),
        findsOneWidget,
      );
      expect(top(tester, 'bookmarks'), lessThan(top(tester, 'episodes')));
    });

    testWidgets('Following and Discover new are adjacent under Podcasts and '
        'All, with bookmarks after them under All', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      for (final filter in ['all', 'podcasts']) {
        await choose(tester, filter);
        expect(top(tester, 'podcasts'), lessThan(top(tester, 'discover')));
        if (filter == 'all') {
          expect(top(tester, 'discover'), lessThan(top(tester, 'bookmarks')));
        }
        for (final other in ['episodes', 'transcripts', 'radio']) {
          final label = find.byKey(ValueKey('panel-group-$other'));
          if (label.evaluate().isEmpty) continue;
          expect(
            tester.getTopLeft(label).dy,
            greaterThan(top(tester, 'discover')),
            reason: '$filter $other',
          );
        }
      }
    });

    testWidgets('a directory failure sits in Discover new with Retry', (
      tester,
    ) async {
      final directory = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'x');
      await pump(tester, service: serviceOf(directory: directory));
      await typeInBar(tester, 'alpha');
      await choose(tester, 'podcasts');
      expect(find.byKey(const ValueKey('panel-group-discover')), findsOne);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('panel-discover-error')))
            .dy,
        greaterThan(top(tester, 'discover')),
      );
      expect(
        find.byKey(const ValueKey('panel-discover-retry')),
        findsOneWidget,
      );
    });
  });

  group('keyboard', () {
    testWidgets('down and up move the highlight across the rows and the '
        'See all row', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      // 1 podcast + 4 episodes + 1 bookmark + 1 directory + See all.
      expect(row(0), findsOneWidget);
      expect(highlighted(tester, row(0)), isFalse);

      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(highlighted(tester, row(0)), isTrue);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(highlighted(tester, row(0)), isFalse);
      expect(highlighted(tester, row(1)), isTrue);
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(highlighted(tester, row(0)), isTrue);

      for (var i = 0; i < 20; i++) {
        await key(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(highlighted(tester, seeAllRow), isTrue);
      expect(barText(tester), 'alpha', reason: 'the caret keys do not edit');
    });

    testWidgets('Enter opens the highlighted podcast', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.byType(PodcastScreen), findsOneWidget);
      expect(panel, findsNothing);
      // It opened inside the Library destination: the sidebar is still there.
      expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    });

    testWidgets('Enter opens the highlighted episode', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      // Rows: podcast, directory, bookmark, then the episodes.
      for (var i = 0; i < 4; i++) {
        await key(tester, LogicalKeyboardKey.arrowDown);
      }
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });

    testWidgets('Enter on a bookmark plays it from that moment', (
      tester,
    ) async {
      final (_, player) = await pump(tester);
      await typeInBar(tester, 'alpha');
      for (var i = 0; i < 3; i++) {
        await key(tester, LogicalKeyboardKey.arrowDown);
      }
      await key(tester, LogicalKeyboardKey.enter);
      expect(player.playCalls.single.$2.guid, 'Alpha story 1');
    });

    testWidgets('Enter with nothing highlighted opens the Search destination '
        'with the query', (tester) async {
      final (service, _) = await pump(tester);
      await typeInBar(tester, 'alpha');
      // The field's own submit (what Enter does when no row is highlighted).
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-title')), findsOneWidget);
      expect(barText(tester), 'alpha');
      expect(service.calls.where((c) => c.$2).isNotEmpty, isTrue);
      expect(
        find.byKey(ValueKey('search-podcast-${alpha.feedUrl}')),
        findsOneWidget,
      );
    });

    testWidgets('Cmd+Enter opens the Search destination', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter, meta: true);
      expect(find.byKey(const ValueKey('search-title')), findsOneWidget);
      expect(find.byType(PodcastScreen), findsNothing);
      expect(
        find.byKey(ValueKey('search-podcast-${alpha.feedUrl}')),
        findsOneWidget,
      );
    });

    testWidgets('Escape closes the panel, a second one clears the field', (
      tester,
    ) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      await key(tester, LogicalKeyboardKey.escape);
      expect(panel, findsNothing);
      expect(barText(tester), 'alpha');
      await key(tester, LogicalKeyboardKey.escape);
      expect(barText(tester), '');
      expect(panel, findsNothing);
    });

    testWidgets('typing again after Escape reopens the panel', (tester) async {
      await pump(tester);
      await typeInBar(tester, 'alpha');
      await key(tester, LogicalKeyboardKey.escape);
      await tester.enterText(barField, 'alph');
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    });
  });

  testWidgets('a click outside closes the panel and keeps the text', (
    tester,
  ) async {
    await pump(tester);
    await typeInBar(tester, 'alpha');
    expect(panel, findsOneWidget);
    await tester.tapAt(const Offset(1250, 850));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(barText(tester), 'alpha');
    expect(find.byType(LibraryScreen), findsOneWidget);
  });

  testWidgets('a click on a row opens it', (tester) async {
    await pump(tester);
    await typeInBar(tester, 'alpha');
    await tester.tap(row(0));
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(panel, findsNothing);
  });

  testWidgets('a pasted link shows one Add row that hands over to the '
      'Search destination', (tester) async {
    await pump(tester);
    await typeInBar(tester, 'https://feeds.example/show.xml');
    expect(find.byKey(const ValueKey('panel-link')), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-group-podcasts')), findsNothing);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(
      highlighted(tester, find.byKey(const ValueKey('panel-link'))),
      isTrue,
    );
    await key(tester, LogicalKeyboardKey.enter);
    expect(panel, findsNothing);
    // Search is the destination shown now (Library is hidden).
    expect(find.byType(LibraryScreen), findsNothing);
    expect(barText(tester), 'https://feeds.example/show.xml');
  });

  testWidgets('with the Search destination open there is no panel: the bar '
      'drives its query as before', (tester) async {
    await pump(tester, tab: ShellTab.search);
    await typeInBar(tester, 'alpha');
    expect(panel, findsNothing);
    expect(inScreenField, findsNothing);
    expect(
      find.byKey(ValueKey('search-podcast-${alpha.feedUrl}')),
      findsOneWidget,
    );
  });

  testWidgets('no bar (mobile, or the flag off): no panel, the screen keeps '
      'its own field', (tester) async {
    await pump(tester, enabled: false, width: 420, tab: ShellTab.search);
    await tester.enterText(inScreenField, 'alpha');
    await tester.pump(debounce);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(
      find.byKey(ValueKey('search-podcast-${alpha.feedUrl}')),
      findsOneWidget,
    );
  });

  testWidgets('a narrow window keeps the panel inside it', (tester) async {
    await pump(tester, width: 420);
    await typeInBar(tester, 'alpha');
    final rect = tester.getRect(panel);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(420));
  });

  group('Discover before typing (S2b)', () {
    late FakeDiscoverApi api;
    late FakeDiscoveryRepository local;

    DiscoverRepository repo() =>
        DiscoverRepository(api: api, cache: MemoryDiscoverCache());

    setUp(() {
      api = FakeDiscoverApi();
      local = FakeDiscoveryRepository()
        ..categories[alpha.feedUrl] = ['History'];
      api.categoryList = [history];
      api.trendingBy['es|'] = [
        discoverPodcastOf('Hoy', author: 'Sergio', categories: [history]),
        discoverPodcastOf('Otro', author: 'Eva'),
        DiscoverPodcast(feedUrl: alpha.feedUrl, title: 'Alpha'),
      ];
      api.trendingBy['es|62'] = [
        discoverPodcastOf('Hoy', author: 'Sergio', categories: [history]),
        discoverPodcastOf('Radar', categories: [history]),
      ];
    });

    Future<void> focusBar(WidgetTester tester) async {
      await tester.tap(barField);
      await tester.pumpAndSettle();
    }

    testWidgets('focusing the empty field opens a compact panel with For you '
        'and Trending, from the same controller; followed podcasts are '
        'not in it', (tester) async {
      await pump(tester, discover: repo(), discovery: local);
      expect(discoverPanel, findsNothing);
      await focusBar(tester);

      expect(discoverPanel, findsOneWidget);
      expect(panel, findsNothing);
      expect(find.text(l10n.discoverForYou), findsOneWidget);
      expect(find.text(l10n.discoverTrending), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey(
            'discover-panel-for-you-https://feeds.example.com/radar.xml',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey(
              'discover-panel-for-you-https://feeds.example.com/radar.xml',
            ),
          ),
          matching: find.textContaining('Because you follow Alpha'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
            'discover-panel-trending-https://feeds.example.com/otro.xml',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Eva'), findsOneWidget);
      expect(
        find.descendant(of: discoverPanel, matching: find.text('Alpha')),
        findsNothing,
      );
      // A podcast already in For you is not repeated under Trending.
      expect(
        find.descendant(of: discoverPanel, matching: find.text('Hoy')),
        findsOneWidget,
      );
      // Compact: at most three rows per shelf, the panel like the search one.
      expect(tester.getSize(discoverPanel).width, lessThanOrEqualTo(640));
      expect(
        tester.getCenter(discoverPanel).dx,
        closeTo(tester.getCenter(barField).dx, 1),
      );
      expect(api.trendingCalls.where((k) => k == 'es|'), hasLength(1));
    });

    testWidgets('typing replaces it with the search panel as today; '
        'clearing the text brings it back', (tester) async {
      await pump(tester, discover: repo(), discovery: local);
      await focusBar(tester);
      expect(discoverPanel, findsOneWidget);

      await typeInBar(tester, 'alpha');
      expect(discoverPanel, findsNothing);
      expect(panel, findsOneWidget);
      // Typing asked nothing more of Discover.
      expect(api.trendingCalls.where((k) => k == 'es|'), hasLength(1));

      await tester.tap(find.byKey(const ValueKey('top-bar-search-clear')));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(discoverPanel, findsOneWidget);
    });

    testWidgets('a row opens the podcast preview and closes the panel; '
        'Escape closes it too', (tester) async {
      await pump(tester, discover: repo(), discovery: local);
      await focusBar(tester);
      await key(tester, LogicalKeyboardKey.escape);
      expect(discoverPanel, findsNothing);

      // ↓ brings it back.
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(discoverPanel, findsOneWidget);
      await tester.tap(
        find.byKey(
          const ValueKey(
            'discover-panel-trending-https://feeds.example.com/otro.xml',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PodcastPreviewScreen), findsOneWidget);
      expect(discoverPanel, findsNothing);
    });

    testWidgets('the arrow keys walk the rows and Enter opens one', (
      tester,
    ) async {
      await pump(tester, discover: repo(), discovery: local);
      await focusBar(tester);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.byType(PodcastPreviewScreen), findsOneWidget);
    });

    testWidgets('nothing in the directory, nothing to show: no panel', (
      tester,
    ) async {
      api.trendingBy.clear();
      await pump(tester, discover: repo(), discovery: local);
      await focusBar(tester);
      expect(discoverPanel, findsNothing);
      expect(panel, findsNothing);
    });

    testWidgets('on the Search destination the panel stays closed', (
      tester,
    ) async {
      await pump(
        tester,
        discover: repo(),
        discovery: local,
        tab: ShellTab.search,
      );
      await focusBar(tester);
      expect(discoverPanel, findsNothing);
    });
  });
}
