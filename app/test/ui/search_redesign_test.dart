import 'dart:async';

import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/add_podcast_screen.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:blackholecast/ui/widgets/cover_image.dart';
import 'package:blackholecast/ui/widgets/filled_search_field.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_network_status.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_recent_searches_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
const debounce = Duration(milliseconds: 400);

final field = find.byKey(const ValueKey('search-field'));
Finder recent(String q) => find.byKey(ValueKey('recent-$q'));
Finder recentRemove(String q) => find.byKey(ValueKey('recent-remove-$q'));

Future<void> open(
  WidgetTester tester, {
  FakeSearchRepository? search,
  FakeRecentSearchesRepository? recents,
  FakePodcastRepository? repo,
  FakeNetworkStatus? network,
  List<Override> overrides = const [],
}) async {
  await pumpApp(
    tester,
    repo ?? FakePodcastRepository(),
    recentSearches: recents,
    network: network,
    overrides: [
      searchRepositoryProvider.overrideWithValue(
        search ?? FakeSearchRepository(),
      ),
      ...overrides,
    ],
  );
  await openTab(tester, ShellTab.search);
}

Future<void> typeAndSearch(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

Future<void> submit(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

void main() {
  group('before typing', () {
    testWidgets('the field is the shared FilledSearchField', (tester) async {
      await open(tester);
      expect(
        find.descendant(of: find.byType(FilledSearchField), matching: field),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(field).autofocus, isTrue);
      expect(
        tester.widget<TextField>(field).textInputAction,
        TextInputAction.search,
      );
    });

    testWidgets(
      'shows the title, the field hint and Explore, with no help lines '
      'and no OPML action',
      (tester) async {
        await open(tester);

        expect(
          tester.widget<Text>(find.byKey(const ValueKey('search-title'))).data,
          l10n.navSearch,
        );
        expect(find.text(l10n.searchFieldHint), findsOneWidget);
        expect(
          find.descendant(of: field, matching: find.byIcon(Icons.search)),
          findsOneWidget,
        );
        // The artboard drops the two help lines: the field says it all.
        expect(find.text(l10n.searchHint), findsNothing);
        expect(find.text(l10n.searchHelpPrivate), findsNothing);
        expect(find.byKey(const ValueKey('discover-explore')), findsOneWidget);
        expect(find.byKey(const ValueKey('search-opml')), findsNothing);
        expect(find.text(l10n.searchRecentTitle.toUpperCase()), findsNothing);
        expect(find.byType(AppBar), findsNothing);
      },
    );

    testWidgets('the recent searches show as chips under the field, most '
        'recent first, with no kicker', (tester) async {
      await open(tester, recents: FakeRecentSearchesRepository(['b', 'a']));

      expect(find.text(l10n.searchRecentTitle.toUpperCase()), findsNothing);
      expect(find.byType(InputChip), findsNWidgets(2));
      expect(
        tester.getTopLeft(recent('b')).dx,
        lessThan(tester.getTopLeft(recent('a')).dx),
      );
      expect(
        tester.getTopLeft(recent('b')).dy,
        tester.getTopLeft(recent('a')).dy,
      );
      expect(
        tester.getTopLeft(recent('b')).dy,
        greaterThan(tester.getBottomLeft(field).dy),
      );
      expect(
        tester.getBottomLeft(recent('b')).dy,
        lessThanOrEqualTo(
          tester.getTopLeft(find.byKey(const ValueKey('discover-explore'))).dy,
        ),
      );
      expect(find.byKey(const ValueKey('discover-explore')), findsOneWidget);
    });

    testWidgets('tapping a recent search runs it again', (tester) async {
      final search = FakeSearchRepository([resultOf('Batman')]);
      await open(
        tester,
        search: search,
        recents: FakeRecentSearchesRepository(['batman']),
      );
      await tester.tap(recent('batman'));
      await tester.pumpAndSettle();

      expect(search.queries, ['batman']);
      expect(find.text('Batman'), findsOneWidget);
      expect(recent('batman'), findsNothing);
      expect(tester.widget<TextField>(field).controller?.text, 'batman');
    });

    testWidgets('each recent search can be removed', (tester) async {
      final store = FakeRecentSearchesRepository(['b', 'a']);
      await open(tester, recents: store);
      await tester.tap(recentRemove('b'));
      await tester.pumpAndSettle();

      expect(store.items, ['a']);
      expect(recent('b'), findsNothing);
      expect(recent('a'), findsOneWidget);
    });

    testWidgets('Clear removes them all and hides the section', (tester) async {
      final store = FakeRecentSearchesRepository(['b', 'a']);
      await open(tester, recents: store);
      await tester.tap(find.byKey(const ValueKey('recent-clear')));
      await tester.pumpAndSettle();

      expect(store.items, isEmpty);
      expect(recent('b'), findsNothing);
      expect(recent('a'), findsNothing);
      expect(find.byKey(const ValueKey('recent-clear')), findsNothing);
    });
  });

  group('recording', () {
    testWidgets('a submitted search is stored; typing alone is not', (
      tester,
    ) async {
      final store = FakeRecentSearchesRepository();
      await open(tester, recents: store);
      await typeAndSearch(tester, 'bat');
      expect(store.items, isEmpty);
      await submit(tester, 'batman');
      expect(store.items, ['batman']);
    });

    testWidgets('keeps five at most, newest first, no case duplicates', (
      tester,
    ) async {
      final store = FakeRecentSearchesRepository();
      await open(tester, recents: store);
      for (final q in ['a', 'b', 'c', 'd', 'e', 'f', 'B']) {
        await submit(tester, q);
      }
      expect(store.items, ['B', 'f', 'e', 'd', 'c']);
    });

    testWidgets('opening or following a result stores the query', (
      tester,
    ) async {
      final store = FakeRecentSearchesRepository();
      final repo = FakePodcastRepository()
        ..result = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
      await open(
        tester,
        recents: store,
        repo: repo,
        search: FakeSearchRepository([resultOf('Alpha')]),
      );
      await typeAndSearch(tester, 'alp');
      await tester.tap(find.widgetWithText(OutlinedButton, l10n.searchFollow));
      await tester.pumpAndSettle();

      expect(store.items, ['alp']);
    });

    testWidgets('URLs are never stored, nor shown as recents', (tester) async {
      final store = FakeRecentSearchesRepository();
      final repo = FakePodcastRepository();
      await open(tester, recents: store, repo: repo);
      await submit(tester, 'https://example.com/feed.xml?token=secret');

      expect(repo.subscribeCalls, hasLength(1));
      expect(store.items, isEmpty);
    });

    testWidgets('typing in URL mode hides the recents', (tester) async {
      await open(tester, recents: FakeRecentSearchesRepository(['a']));
      await tester.enterText(field, 'example.com/feed.xml');
      await tester.pump();
      expect(find.text(l10n.searchRecentTitle.toUpperCase()), findsNothing);
    });
  });

  group('results', () {
    testWidgets('a row has cover, title, author, a one-line decoded text', (
      tester,
    ) async {
      final search = FakeSearchRepository([
        resultOf(
          'Alpha',
          author: 'Al',
          description:
              '<p>Tom &amp; Jerry &eacute;<br>second line</p>\n<p>more</p>',
          imageUrl: Uri.parse('https://example.com/a.png'),
        ),
      ]);
      await open(tester, search: search);
      await typeAndSearch(tester, 'alpha');

      final row = find.widgetWithText(SearchResultRow, 'Alpha');
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byType(CoverImage)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Al')),
        findsOneWidget,
      );
      final description = find.descendant(
        of: row,
        matching: find.text('Tom & Jerry é second line more'),
      );
      expect(description, findsOneWidget);
      expect(tester.widget<Text>(description).maxLines, 1);
      expect(find.textContaining('&amp;'), findsNothing);
    });

    testWidgets('Follow is outlined, Following is quiet, neither is amber', (
      tester,
    ) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await open(
        tester,
        repo: repo,
        search: FakeSearchRepository([resultOf('Alpha'), resultOf('Beta')]),
      );
      await typeAndSearch(tester, 'a');
      final primary = Theme.of(tester.element(find.byType(AddPodcastScreen)))
          .colorScheme
          .primary;

      final alpha = find.widgetWithText(SearchResultRow, 'Alpha');
      final beta = find.widgetWithText(SearchResultRow, 'Beta');
      expect(
        find.descendant(of: alpha, matching: find.text(l10n.searchFollowing)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: alpha, matching: find.text(l10n.searchFollow)),
        findsNothing,
      );
      expect(
        find.descendant(of: beta, matching: find.byType(OutlinedButton)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: beta, matching: find.text(l10n.searchFollow)),
        findsOneWidget,
      );
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(SearchResultRow),
          matching: find.byType(Text),
        ),
      )) {
        expect(text.style?.color, isNot(primary));
      }
      for (final box in tester.widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(SearchResultRow),
          matching: find.byType(DecoratedBox),
        ),
      )) {
        final decoration = box.decoration;
        if (decoration is BoxDecoration) {
          expect(decoration.color, isNot(primary));
        }
      }
    });
  });

  group('URL mode', () {
    testWidgets('a URL shows one Add this feed card with the URL and Add', (
      tester,
    ) async {
      final repo = FakePodcastRepository();
      await open(tester, repo: repo);
      await typeAndSearch(tester, 'example.com/feed.xml');

      final card = find.byKey(const ValueKey('search-url-card'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text(l10n.searchAddFeedTitle)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('example.com/feed.xml')),
        findsOneWidget,
      );
      expect(find.byType(SearchResultRow), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, l10n.searchAddButton));
      await tester.pumpAndSettle();
      expect(
        repo.subscribeCalls.single.feedUrl.toString(),
        'https://example.com/feed.xml',
      );
    });

    testWidgets('no card for a name', (tester) async {
      await open(tester);
      await typeAndSearch(tester, 'alpha');
      expect(find.byKey(const ValueKey('search-url-card')), findsNothing);
    });
  });

  group('states', () {
    testWidgets('loading shows static skeleton rows, no spinner', (
      tester,
    ) async {
      final gate = Completer<void>();
      final search = FakeSearchRepository([resultOf('Alpha')])
        ..gate = gate.future;
      await open(tester, search: search);
      await tester.enterText(field, 'alpha');
      await tester.pump(debounce);
      await tester.pump();

      expect(find.byKey(const ValueKey('search-skeleton')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.bySemanticsLabel(l10n.searchLoading), findsOneWidget);
      // Nothing animates: no animated widget, ticker or spinner in the rows.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('search-skeleton')),
          matching: find.byWidgetPredicate(
            (w) =>
                w is AnimatedWidget ||
                w is ImplicitlyAnimatedWidget ||
                w is ProgressIndicator,
          ),
        ),
        findsNothing,
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-skeleton')), findsNothing);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('empty names the query', (tester) async {
      await open(tester);
      await typeAndSearch(tester, 'zzz');
      expect(find.text(l10n.searchNoResultsFor('zzz')), findsOneWidget);
    });

    testWidgets('a network error offers Retry', (tester) async {
      final search = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'x');
      await open(tester, search: search);
      await typeAndSearch(tester, 'zzz');

      expect(find.text(l10n.searchErrorNetwork), findsOneWidget);
      expect(find.text(l10n.searchOffline), findsNothing);
      search
        ..error = null
        ..results = [resultOf('Zed')];
      await tester.tap(find.text(l10n.searchRetry));
      await tester.pumpAndSettle();
      expect(find.text('Zed'), findsOneWidget);
    });

    testWidgets('offline: a failed search says so and Retry works', (
      tester,
    ) async {
      final search = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'x');
      await open(
        tester,
        search: search,
        network: FakeNetworkStatus(NetworkType.none),
      );
      await typeAndSearch(tester, 'zzz');

      expect(find.text(l10n.searchOffline), findsOneWidget);
      expect(find.text(l10n.searchErrorNetwork), findsNothing);
      search
        ..error = null
        ..results = [resultOf('Zed')];
      await tester.tap(find.text(l10n.searchRetry));
      await tester.pumpAndSettle();
      expect(find.text('Zed'), findsOneWidget);
    });

    testWidgets('the clear button empties the field and the results', (
      tester,
    ) async {
      await open(tester, search: FakeSearchRepository([resultOf('Alpha')]));
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.byKey(const ValueKey('search-clear')));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsNothing);
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      expect(find.byKey(const ValueKey('discover-explore')), findsOneWidget);
    });
  });

  test('the new strings are translated to Spanish and Catalan', () {
    String Function(AppLocalizations) pick(String key) => switch (key) {
      'hint' => (l) => l.searchFieldHint,
      'private' => (l) => l.searchHelpPrivate,
      'recent' => (l) => l.searchRecentTitle,
      'clear' => (l) => l.searchRecentClear,
      'remove' => (l) => l.searchRecentRemove('x'),
      'none' => (l) => l.searchNoResultsFor('x'),
      'offline' => (l) => l.searchOffline,
      'follow' => (l) => l.searchFollow,
      'following' => (l) => l.searchFollowing,
      'add title' => (l) => l.searchAddFeedTitle,
      'add' => (l) => l.searchAddButton,
      _ => (l) => l.searchLoading,
    };
    final en = lookupAppLocalizations(const Locale('en'));
    for (final code in ['es', 'ca']) {
      final loc = lookupAppLocalizations(Locale(code));
      for (final key in [
        'hint',
        'private',
        'recent',
        'clear',
        'remove',
        'none',
        'offline',
        'follow',
        'following',
        'add title',
        'add',
        'loading',
      ]) {
        expect(pick(key)(loc), isNot(pick(key)(en)), reason: '$code $key');
      }
    }
  });
}
