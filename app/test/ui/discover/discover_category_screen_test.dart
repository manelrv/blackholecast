import 'dart:async';

import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_discover.dart';
import '../../support/fake_discovery_repository.dart';
import '../../support/fake_network_status.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// The screen of one category (design `02-explorar-primero`): trending in the
/// chosen language, the same rows and Follow as Search, and its states.
final l10n = lookupAppLocalizations(const Locale('en'));

/// History in the bundled grid (Podcast Index id 28).
const _history = 28;

void main() {
  late FakeDiscoverApi api;
  late MemoryDiscoverCache cache;
  late DateTime now;

  DiscoverRepository repo() =>
      DiscoverRepository(api: api, cache: cache, now: () => now);

  Finder key(String k) => find.byKey(ValueKey(k));

  /// Opens Search and taps the History tile.
  Future<void> openHistory(
    WidgetTester tester, {
    List<Podcast> subscriptions = const [],
    FakePodcastRepository? podcasts,
    FakeNetworkStatus? network,
    String locale = 'en',
  }) async {
    await pumpApp(
      tester,
      podcasts ?? FakePodcastRepository(subscriptions),
      locale: locale,
      discover: repo(),
      discovery: FakeDiscoveryRepository(),
      network: network,
      overrides: [deviceLanguageProvider.overrideWithValue('es-ES')],
    );
    await openTab(tester, ShellTab.search);
    await tester.tap(key('discover-root-$_history'));
    await tester.pumpAndSettle();
  }

  setUp(() {
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    now = DateTime.utc(2026, 12, 2, 12);
  });

  testWidgets('the rows of that category in the chosen language, with the '
      'line that says what they are and how old', (tester) async {
    api.trendingBy['es|28'] = [
      discoverPodcastOf('Hoy', author: 'Sergio'),
      discoverPodcastOf('Antiguo'),
    ];
    await openHistory(tester);

    expect(key('discover-category-screen'), findsOneWidget);
    expect(find.text('History'), findsWidgets);
    expect(
      find.text(
        '${l10n.discoverCategoryIntro('History', 'Español')} '
        '${l10n.discoverUpdatedAgo('1 min')}',
      ),
      findsOneWidget,
    );
    expect(api.trendingCalls.last, 'es|28');
    expect(find.text('Hoy'), findsOneWidget);
    expect(find.text('Sergio'), findsOneWidget);
    expect(find.text('Antiguo'), findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, l10n.searchFollow),
      findsNWidgets(2),
    );
    // Back leads to the grid.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(key('discover-category-screen'), findsNothing);
    expect(key('discover-root-28'), findsOneWidget);
  });

  testWidgets('the title is the category in the app language', (tester) async {
    api.trendingBy['es|28'] = [discoverPodcastOf('Hoy')];
    await openHistory(tester, locale: 'es');

    expect(
      tester.widget<Text>(key('discover-category-title')).data,
      'Historia',
    );
    expect(find.textContaining('Lo más escuchado en Historia'), findsOneWidget);
  });

  testWidgets('Follow subscribes in place and turns into Following', (
    tester,
  ) async {
    api.trendingBy['es|28'] = [discoverPodcastOf('Hoy')];
    final podcasts = FakePodcastRepository();
    await openHistory(tester, podcasts: podcasts);

    await tester.tap(find.widgetWithText(OutlinedButton, l10n.searchFollow));
    await tester.pumpAndSettle();

    expect(
      podcasts.subscribeCalls.single.feedUrl,
      Uri.parse('https://feeds.example.com/hoy.xml'),
    );
    expect(key('discover-category-screen'), findsOneWidget);
    expect(find.text(l10n.searchFollowing), findsOneWidget);
  });

  testWidgets('loading with no copy: placeholder rows and "Updating…"', (
    tester,
  ) async {
    final gate = Completer<void>();
    api.trendingBy['es|28'] = [discoverPodcastOf('Hoy')];
    await pumpApp(
      tester,
      FakePodcastRepository(),
      discover: repo(),
      discovery: FakeDiscoveryRepository(),
      overrides: [deviceLanguageProvider.overrideWithValue('es-ES')],
    );
    await openTab(tester, ShellTab.search);
    api.trendingGate = gate.future;
    await tester.tap(key('discover-root-$_history'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(key('discover-category-skeleton'), findsOneWidget);
    expect(find.text(l10n.discoverUpdating), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(key('discover-category-skeleton'), findsNothing);
    expect(find.text('Hoy'), findsOneWidget);
    expect(find.text(l10n.discoverUpdating), findsNothing);
  });

  testWidgets('a saved copy shows at once with "Updating…"; the answer '
      'replaces it', (tester) async {
    api.trendingBy['es|28'] = [discoverPodcastOf('Viejo')];
    now = now.subtract(const Duration(hours: 3));
    await repo().fetchTrending(languages: ['es'], category: _history);
    now = now.add(const Duration(hours: 3));
    api.trendingBy['es|28'] = [discoverPodcastOf('Nuevo')];
    final gate = Completer<void>();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      discover: repo(),
      discovery: FakeDiscoveryRepository(),
      overrides: [deviceLanguageProvider.overrideWithValue('es-ES')],
    );
    await openTab(tester, ShellTab.search);
    api.trendingGate = gate.future;
    await tester.tap(key('discover-root-$_history'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Viejo'), findsOneWidget);
    expect(find.text(l10n.discoverUpdatingSaved), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.text('Viejo'), findsNothing);
  });

  testWidgets('offline with a saved copy: the copy, its age and Try again', (
    tester,
  ) async {
    api.trendingBy['es|28'] = [discoverPodcastOf('Viejo')];
    now = now.subtract(const Duration(hours: 3));
    await repo().fetchTrending(languages: ['es'], category: _history);
    now = now.add(const Duration(hours: 3));
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    await openHistory(tester, network: FakeNetworkStatus(NetworkType.none));

    expect(find.text('Viejo'), findsOneWidget);
    expect(find.text(l10n.discoverOfflineSaved('3 h')), findsOneWidget);
    // The status line and the intro both say how old it is.
    expect(find.textContaining(l10n.discoverSavedAgo('3 h')), findsNWidgets(2));
    expect(key('discover-category-needs-connection'), findsNothing);

    api.failure = null;
    api.trendingBy['es|28'] = [discoverPodcastOf('Nuevo')];
    await tester.tap(key('discover-category-retry'));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.text(l10n.discoverOfflineSaved('3 h')), findsNothing);
  });

  testWidgets('a category with no copy and no connection says it needs one: '
      'Retry asks again, Other categories goes back to the grid', (
    tester,
  ) async {
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    await openHistory(tester, network: FakeNetworkStatus(NetworkType.none));

    expect(key('discover-category-needs-connection'), findsOneWidget);
    expect(
      find.text(l10n.discoverCategoryNeedsConnectionTitle),
      findsOneWidget,
    );
    expect(find.text(l10n.discoverCategoryNeedsConnectionBody), findsOneWidget);
    expect(find.text('Hoy'), findsNothing);

    api.failure = null;
    api.trendingBy['es|28'] = [discoverPodcastOf('Hoy')];
    await tester.tap(key('discover-category-retry'));
    await tester.pumpAndSettle();
    expect(find.text('Hoy'), findsOneWidget);
    expect(key('discover-category-needs-connection'), findsNothing);

    api.failure = const SearchException(SearchErrorKind.network, 'down');
    // Another category with nothing saved: back through "Other categories".
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(key('discover-root-67'));
    await tester.pumpAndSettle();
    expect(key('discover-category-needs-connection'), findsOneWidget);
    await tester.tap(key('discover-category-others'));
    await tester.pumpAndSettle();
    expect(key('discover-category-screen'), findsNothing);
    expect(key('discover-root-28'), findsOneWidget);
  });

  testWidgets('a category the directory has nothing for says so in one '
      'muted line', (tester) async {
    api.trendingBy['es|28'] = [];
    await openHistory(tester);

    expect(key('discover-category-empty'), findsOneWidget);
    expect(find.text(l10n.discoverTrendingEmpty), findsOneWidget);
    expect(find.textContaining('Updated'), findsNothing);
  });

  testWidgets('the language menu is Discover\'s: choosing one here reloads '
      'the category and stays chosen back on the grid', (tester) async {
    final sub = Podcast(
      feedUrl: Uri.parse('https://example.com/cafe.xml'),
      title: 'Café',
      language: 'es',
    );
    final other = Podcast(
      feedUrl: Uri.parse('https://example.com/en.xml'),
      title: 'English one',
      language: 'en',
    );
    api.trendingBy['en,es|28'] = [discoverPodcastOf('Hoy')];
    api.trendingBy['en|28'] = [discoverPodcastOf('Freshly', language: 'en')];
    await openHistory(tester, subscriptions: [sub, other]);
    expect(api.trendingCalls.last, 'en,es|28');
    expect(find.text('Hoy'), findsOneWidget);

    await tester.tap(key('discover-language-menu'));
    await tester.pumpAndSettle();
    await tester.tap(key('discover-language-en'));
    await tester.pumpAndSettle();

    expect(api.trendingCalls.last, 'en|28');
    expect(find.text('Freshly'), findsOneWidget);
    expect(find.text('Hoy'), findsNothing);
    expect(
      find.textContaining(l10n.discoverCategoryIntro('History', 'English')),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(key('discover-language-current')).data,
      'English',
    );
  });
}
