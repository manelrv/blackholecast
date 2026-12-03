import 'package:flutter/gestures.dart' show kSecondaryButton;

import 'dart:async';

import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_recent_searches_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/fake_search_service.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const debounce = Duration(milliseconds: 400);

final field = find.byKey(const ValueKey('search-field'));

/// The label of a group (its name is also a filter chip).
Finder groupLabel(String group) => find.byKey(ValueKey('search-group-$group'));

final alpha = podcastOf(
  'Alpha',
  author: 'Ana',
  episodes: [for (var i = 1; i <= 7; i++) episodeOf('Alpha story $i')],
);

Bookmark bookmarkOf(String note, {String guid = 'Alpha story 1'}) => Bookmark(
  id: 'b-$note',
  feedUrl: alpha.feedUrl,
  guid: guid,
  position: const Duration(minutes: 2, seconds: 5),
  note: note,
  createdAt: DateTime.utc(2026, 11, 20),
);

FakeSearchService serviceOf({
  FakeSearchRepository? directory,
  int episodes = 1,
  bool bookmarks = true,
}) => FakeSearchService(
  directory: directory ?? FakeSearchRepository([resultOf('Zeta')]),
  podcasts: [alpha],
  episodes: [
    for (final e in alpha.episodes.take(episodes)) episodeHitOf(alpha, e),
  ],
  bookmarks: [
    if (bookmarks)
      BookmarkHit(
        bookmark: bookmarkOf('a story note'),
        episodeTitle: 'Alpha story 1',
        podcastTitle: 'Alpha',
      ),
  ],
);

Future<FakeEpisodePlayer> open(
  WidgetTester tester,
  FakeSearchService service, {
  List<String> recents = const [],
}) async {
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: ShellTab.search,
    player: player,
    recentSearches: FakeRecentSearchesRepository(recents),
    searchService: service,
  );
  return player;
}

Future<void> typeAndSearch(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

double top(String group) =>
    tester0.getTopLeft(find.byKey(ValueKey('search-group-$group'))).dy;

late WidgetTester tester0;

void main() {
  testWidgets('shows the groups in order: podcasts, episodes, bookmarks, '
      'Discover', (tester) async {
    tester0 = tester;
    await open(tester, serviceOf());
    await typeAndSearch(tester, 'alpha');

    expect(groupLabel('podcasts'), findsOneWidget);
    expect(groupLabel('episodes'), findsOneWidget);
    expect(groupLabel('bookmarks'), findsOneWidget);
    expect(groupLabel('discover'), findsOneWidget);
    expect(top('podcasts'), lessThan(top('episodes')));
    expect(top('episodes'), lessThan(top('bookmarks')));
    expect(top('bookmarks'), lessThan(top('discover')));
    expect(find.text('Zeta'), findsOneWidget);
    expect(find.text('a story note'), findsOneWidget);
  });

  testWidgets('a podcast opens its screen; an episode its detail', (
    tester,
  ) async {
    await open(tester, serviceOf());
    await typeAndSearch(tester, 'alpha');

    await tester.tap(find.byKey(ValueKey('search-podcast-${alpha.feedUrl}')));
    await tester.pumpAndSettle();
    expect(find.byType(PodcastScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(ValueKey('search-episode-${alpha.feedUrl}-Alpha story 1')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
  });

  testWidgets(
    'a long press and a right-click on a episode result open the episode '
    'actions',
    (tester) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      for (final secondary in [false, true]) {
        if (secondary) {
          await tester.tap(
            find.byKey(
              ValueKey('search-episode-${alpha.feedUrl}-Alpha story 1'),
            ),
            buttons: kSecondaryButton,
          );
        } else {
          await tester.longPress(
            find.byKey(
              ValueKey('search-episode-${alpha.feedUrl}-Alpha story 1'),
            ),
          );
        }
        await tester.pumpAndSettle();
        for (final label in [
          l10n.episodeDownload,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuPlayNext,
        ]) {
          expect(find.text(label), findsOneWidget, reason: '$secondary $label');
        }
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
      expect(find.byType(EpisodeDetailScreen), findsNothing);
    },
  );

  testWidgets('a bookmark plays its episode from that moment', (tester) async {
    final player = await open(tester, serviceOf());
    await typeAndSearch(tester, 'story');

    await tester.tap(
      find.byKey(const ValueKey('search-bookmark-b-a story note')),
    );
    await tester.pumpAndSettle();
    expect(player.playCalls.single.$2.guid, 'Alpha story 1');
  });

  testWidgets('a bookmark whose episode is not stored is inert', (
    tester,
  ) async {
    final service = serviceOf(bookmarks: false)
      ..bookmarks = [
        BookmarkHit(bookmark: bookmarkOf('gone note', guid: 'missing')),
      ];
    final player = await open(tester, service);
    await typeAndSearch(tester, 'gone');

    await tester.tap(find.byKey(const ValueKey('search-bookmark-b-gone note')));
    await tester.pumpAndSettle();
    expect(player.playCalls, isEmpty);
  });

  testWidgets('the local groups show before Discover answers, with a small '
      'loading line', (tester) async {
    final gate = Completer<void>();
    final directory = FakeSearchRepository([resultOf('Zeta')])
      ..gate = gate.future;
    await open(tester, serviceOf(directory: directory));
    await tester.enterText(field, 'alpha');
    await tester.pump(); // local answers at once, before the debounce
    await tester.pump();

    expect(groupLabel('podcasts'), findsOneWidget);
    expect(find.text('a story note'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-discover-loading')), findsOne);
    expect(directory.queries, isEmpty, reason: 'the directory is debounced');

    await tester.pump(debounce);
    expect(directory.queries, ['alpha']);
    expect(find.byKey(const ValueKey('search-discover-loading')), findsOne);
    expect(find.text('Zeta'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Zeta'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-discover-loading')), findsNothing);
    expect(groupLabel('podcasts'), findsOneWidget);
  });

  testWidgets('a Discover failure keeps the local groups and offers Retry', (
    tester,
  ) async {
    final directory = FakeSearchRepository()
      ..error = const SearchException(SearchErrorKind.network, 'x');
    await open(tester, serviceOf(directory: directory));
    await typeAndSearch(tester, 'alpha');

    expect(groupLabel('podcasts'), findsOneWidget);
    expect(groupLabel('episodes'), findsOneWidget);
    expect(find.text(l10n.searchErrorNetwork), findsOneWidget);
    directory
      ..error = null
      ..results = [resultOf('Zed')];
    await tester.tap(find.byKey(const ValueKey('search-discover-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Zed'), findsOneWidget);
    expect(find.text(l10n.searchErrorNetwork), findsNothing);
    expect(groupLabel('podcasts'), findsOneWidget);
  });

  group('See all', () {
    testWidgets('a group over five rows shows five and "See all N" expands '
        'it in place', (tester) async {
      await open(tester, serviceOf(episodes: 7));
      await typeAndSearch(tester, 'alpha');

      expect(find.textContaining('Alpha story'), findsNWidgets(5 + 1));
      // 5 episode rows, and the bookmark's episode line.
      final seeAll = find.byKey(const ValueKey('search-see-all-episodes'));
      expect(
        find.descendant(of: seeAll, matching: find.text('See all 7')),
        findsOne,
      );
      expect(
        find.byKey(const ValueKey('search-see-all-podcasts')),
        findsNothing,
      );

      await tester.ensureVisible(seeAll);
      await tester.tap(seeAll);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search-see-all-episodes')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('search-episode-${alpha.feedUrl}-Alpha story 7')),
        findsOneWidget,
      );
      // The other groups stay where they were.
      expect(groupLabel('podcasts'), findsOneWidget);
      expect(find.text('Zeta'), findsOneWidget);
    });
  });

  group('filters', () {
    testWidgets('the chips are All, My podcasts, Episodes, Discover', (
      tester,
    ) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      for (final label in [
        l10n.searchFilterAll,
        l10n.searchFilterPodcasts,
        l10n.searchFilterEpisodes,
        l10n.searchFilterDiscover,
      ]) {
        expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
      }
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('search-filter-all')))
            .selected,
        isTrue,
      );
    });

    testWidgets('Episodes shows only episodes, all of them', (tester) async {
      await open(tester, serviceOf(episodes: 7));
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-filter-episodes')));
      await tester.pumpAndSettle();

      expect(groupLabel('episodes'), findsOneWidget);
      expect(groupLabel('podcasts'), findsNothing);
      expect(groupLabel('bookmarks'), findsNothing);
      expect(find.text('Zeta'), findsNothing);
      for (var i = 1; i <= 7; i++) {
        expect(
          find.byKey(
            ValueKey('search-episode-${alpha.feedUrl}-Alpha story $i'),
          ),
          findsOneWidget,
        );
      }
      expect(find.textContaining('See all'), findsNothing);
    });

    testWidgets('My podcasts shows your podcasts and your bookmarks; '
        'Discover only the directory', (tester) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-filter-podcasts')));
      await tester.pumpAndSettle();
      expect(groupLabel('podcasts'), findsOneWidget);
      expect(groupLabel('bookmarks'), findsOneWidget);
      expect(groupLabel('episodes'), findsNothing);
      expect(groupLabel('discover'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('search-filter-discover')));
      await tester.pumpAndSettle();
      expect(find.text('Zeta'), findsOneWidget);
      expect(groupLabel('podcasts'), findsNothing);
    });

    testWidgets('the last filter is remembered for the session', (
      tester,
    ) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-filter-discover')));
      await tester.pumpAndSettle();

      await tester.enterText(field, '');
      await typeAndSearch(tester, 'beta');
      expect(groupLabel('podcasts'), findsNothing);
      expect(find.text('Zeta'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('search-filter-discover')),
            )
            .selected,
        isTrue,
      );
    });
  });

  group('states', () {
    testWidgets('an empty query keeps the start state: help and recents', (
      tester,
    ) async {
      await open(tester, serviceOf(), recents: ['zeta']);
      expect(find.text(l10n.searchHint), findsOneWidget);
      expect(find.byKey(const ValueKey('recent-zeta')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-filter-all')), findsNothing);
    });

    testWidgets('nothing anywhere shows the no-results text and the '
        'paste-link hint', (tester) async {
      await open(tester, FakeSearchService(directory: FakeSearchRepository()));
      await typeAndSearch(tester, 'zzz');
      expect(find.text(l10n.searchNoResultsFor('zzz')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-link-hint')), findsOneWidget);
      expect(groupLabel('podcasts'), findsNothing);
    });

    testWidgets('a link still shows the Add card, no groups', (tester) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'https://feeds.example/show.xml');
      expect(find.byKey(const ValueKey('search-url-card')), findsOneWidget);
      expect(groupLabel('podcasts'), findsNothing);
      expect(find.byKey(const ValueKey('search-filter-all')), findsNothing);
    });

    testWidgets('opening a result records the query as a recent search', (
      tester,
    ) async {
      final recents = FakeRecentSearchesRepository();
      final player = FakeEpisodePlayer();
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        tab: ShellTab.search,
        player: player,
        recentSearches: recents,
        searchService: serviceOf(),
      );
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(ValueKey('search-podcast-${alpha.feedUrl}')));
      await tester.pumpAndSettle();
      expect(recents.items, ['alpha']);
    });
  });

  test('the strings exist in Spanish and Catalan', () {
    for (final code in ['es', 'ca']) {
      final t = lookupAppLocalizations(Locale(code));
      expect(t.searchGroupPodcasts, isNot(l10n.searchGroupPodcasts));
      expect(t.searchSeeAll(7), contains('7'));
      expect(t.searchFilterPodcasts, isNotEmpty);
      expect(t.searchDirectoryLoading, isNotEmpty);
      expect(t.searchSeeAllResults, isNotEmpty);
    }
  });
}
