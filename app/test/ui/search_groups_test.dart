import 'package:flutter/gestures.dart' show kSecondaryButton;

import 'dart:async';

import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/search/search_filter.dart';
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
  testWidgets('shows the groups in order: podcasts, Discover, bookmarks, '
      'episodes', (tester) async {
    tester0 = tester;
    await open(tester, serviceOf());
    await typeAndSearch(tester, 'alpha');

    expect(groupLabel('podcasts'), findsOneWidget);
    expect(groupLabel('episodes'), findsOneWidget);
    expect(groupLabel('bookmarks'), findsOneWidget);
    expect(groupLabel('discover'), findsOneWidget);
    expect(top('podcasts'), lessThan(top('discover')));
    expect(top('discover'), lessThan(top('bookmarks')));
    expect(top('bookmarks'), lessThan(top('episodes')));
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
    testWidgets('the chips are All, Podcasts, Episodes, Radio (S4.1.2)', (
      tester,
    ) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      for (final label in [
        l10n.searchFilterAll,
        l10n.searchFilterPodcasts,
        l10n.searchFilterEpisodes,
        l10n.searchFilterRadio,
      ]) {
        expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
      }
      expect(find.byType(ChoiceChip), findsNWidgets(4));
      expect(
        find.byKey(const ValueKey('search-filter-discover')),
        findsNothing,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('search-filter-all')))
            .selected,
        isTrue,
      );
    });

    testWidgets(
      'Episodes shows its episodes, all of them, and your bookmarks',
      (tester) async {
        await open(tester, serviceOf(episodes: 7));
        await typeAndSearch(tester, 'alpha');
        await tester.tap(find.byKey(const ValueKey('search-filter-episodes')));
        await tester.pumpAndSettle();

        expect(groupLabel('episodes'), findsOneWidget);
        expect(groupLabel('podcasts'), findsNothing);
        expect(groupLabel('bookmarks'), findsOneWidget);
        expect(top('bookmarks'), lessThan(top('episodes')));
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
      },
    );

    testWidgets('Podcasts shows Following then Discover new (the directory), '
        'nothing else', (tester) async {
      tester0 = tester;
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-filter-podcasts')));
      await tester.pumpAndSettle();
      expect(groupLabel('podcasts'), findsOneWidget);
      expect(groupLabel('bookmarks'), findsNothing);
      expect(groupLabel('discover'), findsOneWidget);
      expect(groupLabel('episodes'), findsNothing);
      expect(find.text(l10n.searchGroupPodcasts), findsOneWidget);
      expect(find.text(l10n.searchGroupDiscover), findsOneWidget);
      expect(top('podcasts'), lessThan(top('discover')));
      expect(find.text('Zeta'), findsOneWidget);
      expect(find.text(l10n.searchFollow), findsOneWidget);
    });

    testWidgets('Following and Discover new are adjacent under Podcasts and '
        'All, with bookmarks after them under All', (tester) async {
      tester0 = tester;
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      for (final filter in ['all', 'podcasts']) {
        await tester.tap(find.byKey(ValueKey('search-filter-$filter')));
        await tester.pumpAndSettle();
        expect(top('podcasts'), lessThan(top('discover')), reason: filter);
        if (filter == 'all') {
          expect(top('discover'), lessThan(top('bookmarks')));
          expect(top('bookmarks'), lessThan(top('episodes')));
        }
        // Nothing between the two podcast groups but the directory rows.
        final between = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('search-group-') &&
              !const [
                'podcasts',
                'discover',
              ].contains((w.key! as ValueKey<String>).value.substring(13)) &&
              tester.getTopLeft(find.byWidget(w)).dy > top('podcasts') &&
              tester.getTopLeft(find.byWidget(w)).dy < top('discover'),
        );
        expect(between, findsNothing, reason: filter);
      }
    });

    testWidgets('a loading or failed directory stays in the Discover new '
        'slot, before bookmarks', (tester) async {
      tester0 = tester;
      final directory = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'x');
      await open(tester, serviceOf(directory: directory));
      await typeAndSearch(tester, 'alpha');
      final error = find.byKey(const ValueKey('search-discover-error'));
      expect(top('podcasts'), lessThan(top('discover')));
      expect(tester.getTopLeft(error).dy, greaterThan(top('discover')));
      expect(tester.getTopLeft(error).dy, lessThan(top('bookmarks')));
    });

    testWidgets('Podcasts shows the groups in full, All cuts them', (
      tester,
    ) async {
      tester0 = tester;
      final directory = FakeSearchRepository([
        for (var i = 0; i < 7; i++) resultOf('Zeta $i'),
      ]);
      await open(tester, serviceOf(directory: directory));
      await typeAndSearch(tester, 'alpha');
      expect(find.textContaining('Zeta'), findsNWidgets(5));
      await tester.tap(find.byKey(const ValueKey('search-filter-podcasts')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Zeta'), findsNWidgets(7));
      expect(find.textContaining('See all'), findsNothing);
    });

    testWidgets('a directory failure under Podcasts sits in Discover new and '
        'Retry brings the results', (tester) async {
      tester0 = tester;
      final directory = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'x');
      await open(tester, serviceOf(directory: directory));
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-filter-podcasts')));
      await tester.pumpAndSettle();

      expect(groupLabel('podcasts'), findsOneWidget);
      expect(groupLabel('discover'), findsOneWidget);
      expect(find.text(l10n.searchGroupDiscover), findsOneWidget);
      final error = find.byKey(const ValueKey('search-discover-error'));
      expect(error, findsOneWidget);
      expect(top('podcasts'), lessThan(top('discover')));
      expect(tester.getTopLeft(error).dy, greaterThan(top('discover')));
      directory
        ..error = null
        ..results = [resultOf('Zed')];
      await tester.tap(find.byKey(const ValueKey('search-discover-retry')));
      await tester.pumpAndSettle();
      expect(find.text('Zed'), findsOneWidget);
      expect(error, findsNothing);
    });

    testWidgets('a podcast-only match under Radio shows nothing of podcasts', (
      tester,
    ) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      final radio = find.byKey(const ValueKey('search-filter-radio'));
      await tester.ensureVisible(radio);
      await tester.tap(radio);
      await tester.pumpAndSettle();
      expect(groupLabel('podcasts'), findsNothing);
      expect(groupLabel('discover'), findsNothing);
      expect(groupLabel('episodes'), findsNothing);
    });

    test('the four labels in en, es and ca', () {
      const expected = {
        'en': ['All', 'Podcasts', 'Episodes', 'Radio'],
        'es': ['Todo', 'Podcasts', 'Episodios', 'Radio'],
        'ca': ['Tot', 'Pòdcasts', 'Episodis', 'Ràdio'],
      };
      for (final MapEntry(key: code, value: labels) in expected.entries) {
        final t = lookupAppLocalizations(Locale(code));
        expect([for (final f in SearchFilter.values) f.label(t)], labels);
      }
      expect(SearchFilter.values, hasLength(4));
    });

    test('the group titles in en, es and ca', () {
      const expected = {
        'en': ['Following', 'Discover new'],
        'es': ['Siguiendo', 'Para descubrir'],
        'ca': ['Seguint', 'Per descobrir'],
      };
      for (final MapEntry(key: code, value: titles) in expected.entries) {
        final t = lookupAppLocalizations(Locale(code));
        expect([t.searchGroupPodcasts, t.searchGroupDiscover], titles);
      }
    });

    testWidgets('the chips read Todo, Podcasts, Episodios, Radio in Spanish', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        tab: ShellTab.search,
        recentSearches: FakeRecentSearchesRepository(),
        searchService: serviceOf(),
        locale: 'es',
      );
      await typeAndSearch(tester, 'alpha');
      for (final label in ['Todo', 'Podcasts', 'Episodios', 'Radio']) {
        expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
      }
    });

    testWidgets('the chips read Tot, Pòdcasts, Episodis, Ràdio in Catalan', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        tab: ShellTab.search,
        recentSearches: FakeRecentSearchesRepository(),
        searchService: serviceOf(),
        locale: 'ca',
      );
      await typeAndSearch(tester, 'alpha');
      for (final label in ['Tot', 'Pòdcasts', 'Episodis', 'Ràdio']) {
        expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
      }
    });

    testWidgets('the last filter is remembered for the session', (
      tester,
    ) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-filter-episodes')));
      await tester.pumpAndSettle();

      await tester.enterText(field, '');
      await typeAndSearch(tester, 'beta');
      expect(groupLabel('podcasts'), findsNothing);
      expect(groupLabel('episodes'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('search-filter-episodes')),
            )
            .selected,
        isTrue,
      );
    });
  });

  group('states', () {
    testWidgets('an empty query keeps the start state: Explore and recents', (
      tester,
    ) async {
      await open(tester, serviceOf(), recents: ['zeta']);
      expect(find.byKey(const ValueKey('discover-explore')), findsOneWidget);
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
