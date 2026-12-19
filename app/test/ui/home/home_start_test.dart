import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/account/sign_in_screen.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:blackholecast/ui/discover/discover_labels.dart'
    show discoverResult;
import 'package:blackholecast/ui/home/new_episodes.dart';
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

  group('the list stays while the session lasts', () {
    Future<void> follow(WidgetTester tester, String title) async {
      await tester.tap(
        find.descendant(
          of: trendingRow(title),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder doneButton() => key('home-start-done');

    Future<void> lifecycle(
      WidgetTester tester,
      List<AppLifecycleState> states,
    ) async {
      for (final s in states) {
        tester.binding.handleAppLifecycleStateChanged(s);
        await tester.pumpAndSettle();
      }
    }

    Future<void> tapFollow(WidgetTester tester, String title) async {
      await tester.tap(
        find.descendant(
          of: trendingRow(title),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
    }

    Future<void> elapse(WidgetTester tester, int ms) =>
        tester.pump(Duration(milliseconds: ms));

    Finder seguir() => find.descendant(
      of: key('home-start'),
      matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
    );

    final slotTitles = ['Hora', 'Sobremesa', 'Tinta', 'Ruido'];

    testWidgets('following confirms in place for 0.8 s, then the slot fades '
        'into the next suggestion; nothing else moves', (tester) async {
      await open(tester);
      final tops = {
        for (final t in [...slotTitles, 'Quinto'])
          if (t != 'Quinto') t: tester.getTopLeft(trendingRow(t)),
      };
      await tapFollow(tester, 'Hora');
      expect(key('home-start'), findsOneWidget);
      expect(key('home-start-row'), findsNothing);
      // Confirmation: "Following" in place, no new row yet, still 3 to follow.
      expect(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.text(l10n.searchFollowing),
        ),
        findsOneWidget,
      );
      await elapse(tester, 700);
      expect(trendingRow('Quinto'), findsNothing);
      expect(trendingRow('Hora'), findsOneWidget);
      // Swap, then the fade ends.
      await elapse(tester, 150);
      await elapse(tester, 400);
      await tester.pumpAndSettle();
      expect(trendingRow('Hora'), findsNothing);
      expect(trendingRow('Quinto'), findsOneWidget);
      expect(tester.getTopLeft(trendingRow('Quinto')), tops['Hora']);
      for (final t in ['Sobremesa', 'Tinta', 'Ruido']) {
        expect(tester.getTopLeft(trendingRow(t)), tops[t], reason: t);
      }
      expect(seguir(), findsNWidgets(4));
    });

    testWidgets('the incoming row ignores taps while it fades in', (
      tester,
    ) async {
      await open(tester);
      await tapFollow(tester, 'Hora');
      await elapse(tester, 800);
      await elapse(tester, 50);
      expect(trendingRow('Quinto'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: trendingRow('Quinto'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(podcasts.subscribeCalls.length, 1);
      await elapse(tester, 400);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: trendingRow('Quinto'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pump();
      expect(podcasts.subscribeCalls.length, 2);
      await elapse(tester, 1500);
      await tester.pumpAndSettle();
    });

    testWidgets('with the suggestions exhausted the slot stays "Following"', (
      tester,
    ) async {
      api.homeBy['es'] = api.homeBy['es']!.take(4).toList();
      await open(tester);
      await tapFollow(tester, 'Hora');
      await elapse(tester, 1200);
      await tester.pumpAndSettle();
      expect(trendingRow('Hora'), findsOneWidget);
      expect(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.text(l10n.searchFollowing),
        ),
        findsOneWidget,
      );
      expect(seguir(), findsNWidgets(3));
    });

    testWidgets('with reduced motion the swap keeps the confirmation and '
        'drops the fade', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      await tapFollow(tester, 'Hora');
      await elapse(tester, 700);
      expect(trendingRow('Hora'), findsOneWidget);
      await elapse(tester, 150);
      // Replaced already, with no cross-fade in between.
      expect(trendingRow('Hora'), findsNothing);
      expect(trendingRow('Quinto'), findsOneWidget);
      await elapse(tester, 400);
      await tester.pumpAndSettle();
    });

    testWidgets('the header shows the covers of what was followed, three '
        'at most and "+N" beyond', (tester) async {
      await open(tester);
      final cover = key('home-start-followed-cover');
      expect(cover, findsNothing);
      await tapFollow(tester, 'Hora');
      expect(cover, findsNWidgets(1));
      await elapse(tester, 1200);
      for (final t in ['Sobremesa', 'Tinta']) {
        await tapFollow(tester, t);
        await elapse(tester, 1200);
      }
      expect(cover, findsNWidgets(3));
      expect(find.text('+1'), findsNothing);
      await tapFollow(tester, 'Ruido');
      await elapse(tester, 1200);
      await tester.pumpAndSettle();
      expect(cover, findsNWidgets(3));
      expect(find.text('+1'), findsOneWidget);
      expect(find.text(l10n.homeStartFollowing(4)), findsOneWidget);
    });

    testWidgets('each follow shows "Following {title}" with Undo; only the '
        'last can be undone', (tester) async {
      await open(tester);
      await tapFollow(tester, 'Hora');
      expect(find.text(l10n.homeStartFollowedSnack('Hora')), findsOneWidget);
      await elapse(tester, 1200);
      await tapFollow(tester, 'Sobremesa');
      await tester.pumpAndSettle();
      expect(find.text(l10n.homeStartFollowedSnack('Hora')), findsNothing);
      expect(
        find.text(l10n.homeStartFollowedSnack('Sobremesa')),
        findsOneWidget,
      );
      expect(find.text(l10n.homeStartUndo), findsOneWidget);
      await elapse(tester, 1200);
      await tester.pumpAndSettle();
    });

    testWidgets('the "Following {title}" notice goes away by itself', (
      tester,
    ) async {
      await open(tester);
      await tapFollow(tester, 'Hora');
      expect(find.text(l10n.homeStartFollowedSnack('Hora')), findsOneWidget);
      // The snackbar's own timer starts once it has slid in.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text(l10n.homeStartFollowedSnack('Hora')), findsNothing);
      expect(find.text(l10n.homeStartUndo), findsNothing);
    });

    testWidgets('Undo before the swap unfollows without asking and the row '
        'goes back to Follow', (tester) async {
      await open(tester);
      await tapFollow(tester, 'Hora');
      await elapse(tester, 300);
      await tester.tap(find.text(l10n.homeStartUndo));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(AlertDialog), findsNothing);
      expect(podcasts.unsubscribeCalls.single.toString(), feed('Hora'));
      await elapse(tester, 1500);
      await tester.pumpAndSettle();
      expect(trendingRow('Quinto'), findsNothing);
      expect(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Undo after the swap puts the podcast back in its slot', (
      tester,
    ) async {
      await open(tester);
      final top = tester.getTopLeft(trendingRow('Hora'));
      await tapFollow(tester, 'Hora');
      await elapse(tester, 800);
      await elapse(tester, 400);
      expect(trendingRow('Quinto'), findsOneWidget);
      await tester.tap(find.text(l10n.homeStartUndo));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(podcasts.unsubscribeCalls.single.toString(), feed('Hora'));
      await elapse(tester, 500);
      await tester.pumpAndSettle();
      expect(trendingRow('Quinto'), findsNothing);
      expect(tester.getTopLeft(trendingRow('Hora')), top);
      expect(seguir(), findsNWidgets(4));
    });

    testWidgets('a podcast followed before the session is never offered as '
        'a new suggestion', (tester) async {
      await open(tester);
      await podcasts.subscribe(Uri.parse(feed('Quinto')));
      await tester.pumpAndSettle();
      await tapFollow(tester, 'Hora');
      await elapse(tester, 1200);
      await tester.pumpAndSettle();
      expect(trendingRow('Quinto'), findsNothing);
      expect(
        find.descendant(
          of: key('home-start'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
        findsNWidgets(3),
      );
    });

    testWidgets('the count and Done show only after a follow, and the count '
        'is announced', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      expect(doneButton(), findsNothing);
      expect(find.text(l10n.homeStartFollowing(1)), findsNothing);
      await follow(tester, 'Hora');
      expect(find.text(l10n.homeStartFollowing(1)), findsOneWidget);
      expect(doneButton(), findsOneWidget);
      expect(
        find.bySemanticsLabel(l10n.homeStartDoneSemantics),
        findsOneWidget,
      );
      expect(
        tester
            .getSemantics(find.text(l10n.homeStartFollowing(1)))
            .flagsCollection
            .isLiveRegion,
        isTrue,
      );
      await follow(tester, 'Sobremesa');
      expect(find.text(l10n.homeStartFollowing(2)), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the Spanish and Catalan copy of the count and Done', (
      tester,
    ) async {
      await open(tester, locale: 'es');
      await tester.tap(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.widgetWithText(
            OutlinedButton,
            l10nOf('es').searchFollow,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sigues 1'), findsOneWidget);
      expect(find.text('Listo'), findsOneWidget);
      expect(l10nOf('ca').homeStartFollowing(2), 'Segueixes 2');
      expect(l10nOf('ca').homeStartDone, 'Fet');
    });

    testWidgets('Done with one or two subscriptions leaves "Keep '
        'discovering"', (tester) async {
      await open(tester);
      await follow(tester, 'Hora');
      await follow(tester, 'Sobremesa');
      await tester.tap(doneButton());
      await tester.pumpAndSettle();
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsOneWidget);
    });

    testWidgets('three follows keep the list open; Done then leaves nothing', (
      tester,
    ) async {
      await open(tester);
      await follow(tester, 'Hora');
      await follow(tester, 'Sobremesa');
      await follow(tester, 'Tinta');
      expect(key('home-start'), findsOneWidget);
      expect(find.text(l10n.homeStartFollowing(3)), findsOneWidget);
      await tester.tap(doneButton());
      await tester.pumpAndSettle();
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsNothing);
    });

    testWidgets('back from the background closes it', (tester) async {
      await open(tester);
      await follow(tester, 'Hora');
      await lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsOneWidget);
    });

    testWidgets('a mere inactive (a system dialog) does not close it', (
      tester,
    ) async {
      await open(tester);
      await follow(tester, 'Hora');
      await lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      expect(key('home-start'), findsOneWidget);
      expect(key('home-start-row'), findsNothing);
    });

    testWidgets('unfollowing everything shows the full block again', (
      tester,
    ) async {
      await open(tester);
      await follow(tester, 'Hora');
      await podcasts.unsubscribe(Uri.parse(feed('Hora')));
      await tester.pumpAndSettle();
      expect(key('home-start'), findsOneWidget);
      expect(find.text(l10n.homeStartHint), findsOneWidget);
      expect(doneButton(), findsNothing);
    });

    testWidgets('after Done, back to no subscriptions opens it again', (
      tester,
    ) async {
      await open(tester);
      await follow(tester, 'Hora');
      await tester.tap(doneButton());
      await tester.pumpAndSettle();
      await podcasts.unsubscribe(Uri.parse(feed('Hora')));
      await tester.pumpAndSettle();
      expect(key('home-start'), findsOneWidget);
    });

    testWidgets('while open it is above New episodes', (tester) async {
      await open(tester);
      expect(
        tester.getTopLeft(key('home-start')).dy,
        lessThan(tester.getTopLeft(find.byType(NewEpisodesBlock)).dy),
      );
    });

    testWidgets('Done collapses with an animation', (tester) async {
      await open(tester);
      await follow(tester, 'Hora');
      await tester.tap(doneButton());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Still on its way out.
      expect(key('home-start'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(key('home-start'), findsNothing);
    });

    testWidgets('with reduced motion Done collapses at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      await follow(tester, 'Hora');
      await tester.tap(doneButton());
      await tester.pump();
      expect(key('home-start'), findsNothing);
    });
  });

  group('Following stays a static label outside the start block', () {
    testWidgets('tapping it opens the podcast and nothing unfollows', (
      tester,
    ) async {
      var opened = 0;
      var follows = 0;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SearchResultRow(
              result: discoverResult(discoverPodcastOf('Hora')),
              following: true,
              busy: false,
              enabled: true,
              onOpen: () => opened++,
              onFollow: () => follows++,
            ),
          ),
        ),
      );
      await tester.tap(find.text(l10n.searchFollowing));
      await tester.pump();
      expect(opened, 1);
      expect(follows, 0);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  group('a library arriving from elsewhere closes the list', () {
    Future<void> subscribeThree() async {
      for (final t in ['Alpha', 'Bravo', 'Cabal']) {
        await podcasts.subscribe(Uri.parse('https://example.com/$t.xml'));
      }
    }

    testWidgets('after Import OPML, 3+ subscriptions leave no block', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(key('home-start-import'));
      await tester.pumpAndSettle();
      await subscribeThree();
      await tester.pumpAndSettle();
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsNothing);
    });

    testWidgets('after Sign in, a synced library leaves no block', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(key('home-start-sign-in'));
      await tester.pumpAndSettle();
      await subscribeThree();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(key('home-start'), findsNothing);
      expect(key('home-start-row'), findsNothing);
    });

    testWidgets('a cancelled import still shows the full block, and a '
        'follow then keeps it open', (tester) async {
      await open(tester);
      await tester.tap(key('home-start-import'));
      await tester.pumpAndSettle();
      expect(key('home-start'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: trendingRow('Hora'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('home-start'), findsOneWidget);
      expect(find.text(l10n.homeStartFollowing(1)), findsOneWidget);
    });

    testWidgets('the Search tile does not close it', (tester) async {
      await open(tester);
      await tester.tap(key('home-start-search'));
      await tester.pumpAndSettle();
      await podcasts.subscribe(Uri.parse('https://example.com/Alpha.xml'));
      await tester.pumpAndSettle();
      // Home is on the other tab, offstage but still open.
      expect(
        find.byKey(const ValueKey('home-start'), skipOffstage: false),
        findsOneWidget,
      );
    });
  });
}
