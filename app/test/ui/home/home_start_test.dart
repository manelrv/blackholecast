import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/account/sign_in_screen.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_discover.dart';
import '../../support/fake_opml_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

AppLocalizations l10nOf(String locale) =>
    lookupAppLocalizations(Locale(locale));

final l10n = l10nOf('en');

/// Home for someone with no (or few) subscriptions, with Podcast Index's
/// trending answered by [api] in Spanish.
late FakeDiscoverApi api;
late MemoryDiscoverCache cache;
late FakePodcastRepository podcasts;
late FakeOpmlFilePicker picker;
late FakeAccountRepository account;
late DateTime now;

Future<void> open(
  WidgetTester tester, {
  List<Podcast> subscriptions = const [],
  String locale = 'en',
  String device = 'es-ES',
  bool settle = true,
}) async {
  podcasts = FakePodcastRepository(subscriptions);
  await pumpApp(
    tester,
    podcasts,
    locale: locale,
    tab: ShellTab.home,
    discover: DiscoverRepository(api: api, cache: cache, now: () => now),
    overrides: [
      deviceLanguageProvider.overrideWithValue(device),
      opmlFilePickerProvider.overrideWithValue(picker),
      accountRepositoryProvider.overrideWithValue(account),
      homeClockProvider.overrideWithValue(() => DateTime(2026, 12, 6, 12)),
    ],
  );
}

Finder key(String k) => find.byKey(ValueKey(k));
String feed(String title) =>
    'https://feeds.example.com/${title.toLowerCase()}.xml';

Finder trendingRow(String title) => key('home-start-trending-${feed(title)}');

Podcast followed(String title) => podcastOf(title);

void main() {
  setUp(() {
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    picker = FakeOpmlFilePicker();
    account = FakeAccountRepository();
    now = DateTime.utc(2026, 12, 6, 12);
    api.homeBy['es'] = [
      discoverPodcastOf('Hora', author: 'Marta'),
      discoverPodcastOf('Sobremesa', author: 'Pau'),
      discoverPodcastOf('Tinta', author: 'Colectivo'),
      discoverPodcastOf('Ruido', author: 'Elena'),
      discoverPodcastOf('Quinto', author: 'Otra'),
    ];
  });

  group('no subscriptions: Start here (S2)', () {
    testWidgets('recommended in the device language with Follow, and the three '
        'ways to start', (tester) async {
      await open(tester);
      expect(key('home-start'), findsOneWidget);
      expect(find.text(l10n.homeStartKicker.toUpperCase()), findsOneWidget);
      expect(find.text(l10n.homeStartRecommendedIn('Español')), findsOneWidget);
      expect(find.text(l10n.homeStartRecommendedSubtitle), findsOneWidget);
      // The first four of the directory's answer, each with Follow.
      for (final t in ['Hora', 'Sobremesa', 'Tinta', 'Ruido']) {
        expect(trendingRow(t), findsOneWidget, reason: t);
      }
      expect(trendingRow('Quinto'), findsNothing);
      expect(
        find.descendant(
          of: key('home-start'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
        findsNWidgets(4),
      );
      for (final k in [
        'home-start-search',
        'home-start-import',
        'home-start-sign-in',
      ]) {
        expect(key(k), findsOneWidget, reason: k);
      }
      expect(find.text(l10n.navSearch), findsWidgets);
      expect(find.text(l10n.opmlImportAction), findsOneWidget);
      expect(find.text(l10n.accountSignIn), findsOneWidget);
      expect(find.text(l10n.homeStartHint), findsOneWidget);
    });

    testWidgets('Lists and the four activity tiles are hidden', (tester) async {
      await open(tester);
      expect(find.text(l10n.smartListsHeader), findsNothing);
      expect(find.text(l10n.smartListNewCard), findsNothing);
      expect(find.text(l10n.homeActivity), findsNothing);
      for (final id in ['history', 'downloads', 'bookmarks', 'stats']) {
        expect(key('home-activity-$id'), findsNothing, reason: id);
      }
      expect(find.text(l10n.homeNothingYet), findsNothing);
    });

    testWidgets('it asks the home suggestions, not trending, with its own '
        'cache entry, for the device language', (tester) async {
      await open(tester);
      expect(api.trendingCalls, isEmpty);
      expect(api.homeCalls, ['es']);
      expect(cache.values.keys, ['home|es']);
    });

    testWidgets('the Spanish and Catalan copy', (tester) async {
      await open(tester, locale: 'es');
      final es = l10nOf('es');
      expect(find.text(es.homeStartRecommendedIn('español')), findsOneWidget);
      expect(find.text('Recomendados en español'), findsOneWidget);
      expect(find.text(es.homeStartKicker.toUpperCase()), findsOneWidget);
    });

    testWidgets('the Catalan copy', (tester) async {
      api.homeBy['ca'] = [discoverPodcastOf('Hora', language: 'ca')];
      await open(tester, locale: 'ca', device: 'ca-ES');
      expect(find.text('Recomanats en català'), findsOneWidget);
      expect(find.text('COMENÇA AQUÍ'), findsOneWidget);
      expect(trendingRow('Hora'), findsOneWidget);
    });

    testWidgets('an unknown device language asks for any and says only '
        '"Recommended podcasts"', (tester) async {
      api.homeBy[''] = [discoverPodcastOf('Hora', language: null)];
      await open(tester, device: '');
      expect(api.homeCalls, ['']);
      expect(find.text(l10n.homeStartRecommended), findsOneWidget);
    });

    testWidgets('a cached copy shows at once and a failed ask keeps it', (
      tester,
    ) async {
      await DiscoverRepository(
        api: api,
        cache: cache,
        now: () => now.subtract(const Duration(hours: 3)),
      ).fetchHomeSuggestions(language: 'es');
      api.failure = const SearchException(SearchErrorKind.network, 'down');
      await open(tester);
      expect(trendingRow('Hora'), findsOneWidget);
      expect(key('home-start-error'), findsNothing);
    });

    testWidgets('Follow subscribes in place', (tester) async {
      await open(tester);
      await tester.tap(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pumpAndSettle();
      expect(podcasts.subscribeCalls.single.feedUrl.toString(), feed('Hora'));
    });

    testWidgets('Follow is named after its podcast for a screen reader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(
        find.bySemanticsLabel(l10n.searchFollowTitle('Hora')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('the tiles are a group with a name and 44 px targets', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(find.bySemanticsLabel(l10n.homeStartMoreWays), findsOneWidget);
      for (final k in [
        'home-start-search',
        'home-start-import',
        'home-start-sign-in',
      ]) {
        expect(tester.getSize(key(k)).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(key(k)).width, greaterThanOrEqualTo(44));
      }
      handle.dispose();
    });
  });

  group('trending states', () {
    testWidgets('loading: a skeleton, then the rows', (tester) async {
      final gate = Future<void>.delayed(const Duration(seconds: 1));
      api.trendingGate = gate;
      await open(tester);
      // Still waiting for the directory.
      expect(find.byType(SearchSkeleton), findsOneWidget);
      expect(trendingRow('Hora'), findsNothing);
      // The actions do not wait.
      expect(key('home-start-search'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byType(SearchSkeleton), findsNothing);
      expect(trendingRow('Hora'), findsOneWidget);
    });

    testWidgets('error and nothing saved: says so with Try again, which asks '
        'again', (tester) async {
      api.failure = const SearchException(SearchErrorKind.network, 'down');
      await open(tester);
      expect(key('home-start-error'), findsOneWidget);
      expect(find.text(l10n.discoverDownTitle), findsOneWidget);
      expect(find.text(l10n.discoverUnavailableBody), findsOneWidget);
      expect(find.byType(SearchSkeleton), findsNothing);
      expect(trendingRow('Hora'), findsNothing);
      // The three ways to start are still there.
      expect(key('home-start-search'), findsOneWidget);

      api.failure = null;
      await tester.tap(find.widgetWithText(TextButton, l10n.searchRetry));
      await tester.pumpAndSettle();
      expect(key('home-start-error'), findsNothing);
      expect(trendingRow('Hora'), findsOneWidget);
      expect(api.homeCalls.length, 2);
    });

    testWidgets('empty answer: one muted line, the actions stay', (
      tester,
    ) async {
      api.homeBy['es'] = [];
      await open(tester);
      expect(find.text(l10n.homeStartTrendingEmpty), findsOneWidget);
      expect(find.byType(SearchSkeleton), findsNothing);
      expect(key('home-start-error'), findsNothing);
      expect(key('home-start-search'), findsOneWidget);
      expect(find.text(l10n.homeStartHint), findsOneWidget);
    });

    testWidgets('no server in this build: no trending block, only the '
        'actions and the hint', (tester) async {
      api.failure = const SearchException(
        SearchErrorKind.notConfigured,
        'no server',
      );
      await open(tester);
      expect(key('home-start-error'), findsNothing);
      expect(find.byType(SearchSkeleton), findsNothing);
      expect(find.text(l10n.homeStartRecommendedIn('Español')), findsNothing);
      expect(key('home-start-search'), findsOneWidget);
      expect(find.text(l10n.homeStartHint), findsOneWidget);
    });
  });

  group('the ways to start', () {
    testWidgets('Search shows the Search tab', (tester) async {
      await open(tester);
      await tester.tap(key('home-start-search'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        ShellTab.search.index,
      );
    });

    testWidgets('Import OPML runs the import flow', (tester) async {
      await open(tester);
      await tester.tap(key('home-start-import'));
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
    });

    testWidgets('Sign in opens the sign-in screen', (tester) async {
      await open(tester);
      await tester.tap(key('home-start-sign-in'));
      await tester.pumpAndSettle();
      expect(find.byType(SignInScreen), findsOneWidget);
    });
  });

  group('one or two subscriptions: one row (S2)', () {
    testWidgets('the block shrinks to "Keep discovering", Lists and activity '
        'return', (tester) async {
      await open(tester, subscriptions: [followed('Alpha')]);
      expect(key('home-start'), findsNothing);
      expect(trendingRow('Hora'), findsNothing);
      expect(key('home-start-row'), findsOneWidget);
      expect(find.text(l10n.homeStartKeepDiscovering), findsOneWidget);
      expect(find.text(l10n.homeStartRecommendedIn('Español')), findsOneWidget);
      expect(find.text(l10n.homeStartHint), findsNothing);
      await tester.scrollUntilVisible(
        find.text(l10n.homeActivity),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(l10n.smartListsHeader), findsOneWidget);
      expect(find.text(l10n.homeActivity), findsOneWidget);
    });

    testWidgets('still a row with two subscriptions', (tester) async {
      await open(tester, subscriptions: [followed('Alpha'), followed('Bravo')]);
      expect(key('home-start-row'), findsOneWidget);
    });

    testWidgets('the row opens the Search tab and is named for a screen '
        'reader', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, subscriptions: [followed('Alpha')]);
      expect(
        find.bySemanticsLabel(
          l10n.homeStartMoreSemantics(l10n.homeStartRecommendedIn('Español')),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSize(key('home-start-row')).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(key('home-start-row'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        ShellTab.search.index,
      );
      handle.dispose();
    });

    testWidgets('following the first podcast shrinks the block live', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsOneWidget);
    });
  });

  group('three subscriptions: gone (S2)', () {
    testWidgets('no block and no row; Lists and activity as before', (
      tester,
    ) async {
      await open(
        tester,
        subscriptions: [
          followed('Alpha'),
          followed('Bravo'),
          followed('Cabal'),
        ],
      );
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsNothing);
      expect(api.homeCalls, isEmpty);
      await tester.scrollUntilVisible(
        find.text(l10n.homeActivity),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(l10n.smartListsHeader), findsOneWidget);
      expect(key('home-activity-history'), findsOneWidget);
    });

    testWidgets('the third follow removes the row', (tester) async {
      await open(tester, subscriptions: [followed('Alpha'), followed('Bravo')]);
      expect(key('home-start-row'), findsOneWidget);
      await podcasts.subscribe(Uri.parse('https://example.com/cabal.xml'));
      await tester.pumpAndSettle();
      expect(key('home-start-row'), findsNothing);
    });
  });
}
