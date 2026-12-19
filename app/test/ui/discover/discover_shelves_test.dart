import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discovery.dart' show SoundbiteEntry;
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/episode_menu_expect.dart';
import '../../support/fake_discover.dart';
import '../../support/fake_discovery_repository.dart';
import '../../support/fake_network_status.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/pump_app.dart';

/// The Search tab before typing (discovery T5, `04-mezcla`): the shelves from
/// the device cache, the directory after, and the states between.
final l10n = lookupAppLocalizations(const Locale('en'));

const _rss =
    '<rss version="2.0"><channel><title>Alpha</title><item><title>Pilot</title>'
    '<guid>g1</guid><enclosure url="https://cdn.example.com/p.mp3" '
    'type="audio/mpeg" length="1"/></item></channel></rss>';

void main() {
  late FakeDiscoverApi api;
  late MemoryDiscoverCache cache;
  late FakeDiscoveryRepository local;
  late DateTime now;

  // A podcast of the user: Spanish, History.
  Podcast followed(String title, {List<Episode> episodes = const []}) =>
      Podcast(
        feedUrl: Uri.parse('https://example.com/${title.toLowerCase()}.xml'),
        title: title,
        language: 'es',
        episodes: episodes,
      );

  DiscoverRepository repo() =>
      DiscoverRepository(api: api, cache: cache, now: () => now);

  Future<void> open(
    WidgetTester tester, {
    List<Podcast> subscriptions = const [],
    FakeNetworkStatus? network,
    FakePodcastRepository? podcasts,
    bool settle = true,
    String locale = 'en',
  }) async {
    await pumpApp(
      tester,
      podcasts ?? FakePodcastRepository(subscriptions),
      locale: locale,
      discover: repo(),
      discovery: local,
      network: network,
      overrides: [
        deviceLanguageProvider.overrideWithValue('es-ES'),
        feedFetcherProvider.overrideWithValue(
          FeedFetcher(
            client: MockClient((_) async => http.Response(_rss, 200)),
            userAgent: 'test',
          ),
        ),
      ],
    );
    if (settle) {
      await openTab(tester, ShellTab.search);
    } else {
      await tester.tap(
        find.byType(NavigationDestination).at(ShellTab.search.index),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  setUp(() {
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    local = FakeDiscoveryRepository();
    now = DateTime.utc(2026, 12, 2, 12);
  });

  testWidgets('Para ti explains itself and Trending says how old it is; '
      'followed podcasts are in neither', (tester) async {
    final sub = followed('Café');
    local.categories[sub.feedUrl] = ['History'];
    api.categoryList = [history, science];
    api.trendingBy['es|'] = [
      discoverPodcastOf('Hoy', author: 'Sergio', categories: [history]),
      discoverPodcastOf('Fisica', categories: [science]),
      DiscoverPodcast(
        feedUrl: sub.feedUrl,
        title: 'Café',
        language: 'es',
        categories: [history],
      ),
    ];
    // Para ti asks the trending of the library's own categories, not the chips'.
    api.trendingBy['es|62'] = api.trendingBy['es|']!;
    await open(tester, subscriptions: [sub]);

    expect(key('discover-for-you'), findsOneWidget);
    expect(
      find.descendant(
        of: key('discover-for-you-https://feeds.example.com/hoy.xml'),
        matching: find.textContaining('Because you follow Café · History'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining(', Español'), findsOneWidget);
    expect(find.text(l10n.discoverTrending), findsOneWidget);
    expect(find.text(l10n.discoverUpdatedAgo('1 min')), findsOneWidget);
    expect(
      key('discover-trending-https://feeds.example.com/fisica.xml'),
      findsOneWidget,
    );
    // Hoy is in both shelves (each its row); Café, followed, in neither.
    expect(find.text('Hoy'), findsNWidgets(2));
    expect(find.text('Café'), findsNothing);
    expect(key('discover-no-subs'), findsNothing);
  });

  testWidgets('the language segments (Todos first) and the category chips '
      '(Todas first) choose what trending asks', (tester) async {
    final sub = followed('Café');
    api.categoryList = [history, science];
    api.trendingBy['es|62'] = [discoverPodcastOf('Hoy')];
    await open(tester, subscriptions: [sub]);

    expect(key('discover-language-all'), findsOneWidget);
    expect(key('discover-language-es'), findsOneWidget);
    expect(key('discover-category-all'), findsOneWidget);
    expect(
      tester.getTopLeft(key('discover-language-all')).dx,
      lessThan(tester.getTopLeft(key('discover-language-es')).dx),
    );
    await tester.tap(key('discover-category-62'));
    await tester.pumpAndSettle();

    expect(api.trendingCalls.last, 'es|62');
    expect(find.text('${l10n.discoverTrending} · History'), findsOneWidget);
    expect(find.text('Hoy'), findsOneWidget);

    await tester.tap(key('discover-language-es'));
    await tester.pumpAndSettle();
    expect(api.trendingCalls.last, 'es|62');
  });

  testWidgets('a trending row opens the preview and Follow subscribes', (
    tester,
  ) async {
    api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
    final podcasts = FakePodcastRepository()
      ..result = podcastOf('Hoy', episodes: [episodeOf('Pilot')]);
    await open(tester, podcasts: podcasts);

    await tester.tap(find.text('Hoy'));
    await tester.pumpAndSettle();
    expect(find.byType(PodcastPreviewScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: key('discover-trending-https://feeds.example.com/hoy.xml'),
        matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      podcasts.subscribeCalls.single.feedUrl,
      Uri.parse('https://feeds.example.com/hoy.xml'),
    );
  });

  testWidgets('without subscriptions: the card, no Para ti, trending in the '
      'device language', (tester) async {
    api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
    await open(tester);

    expect(key('discover-no-subs'), findsOneWidget);
    expect(find.text(l10n.discoverNoSubsTitle), findsOneWidget);
    expect(key('discover-for-you'), findsNothing);
    expect(find.text('${l10n.discoverTrending} · Español'), findsOneWidget);
    expect(
      find.textContaining(l10n.discoverTrendingDeviceLanguage),
      findsOneWidget,
    );
    expect(find.text('Hoy'), findsOneWidget);
  });

  testWidgets('loading: the saved copy shows at once with "Updating…"; the '
      'answer replaces it', (tester) async {
    // A copy from 3 h ago.
    api.trendingBy['es|'] = [discoverPodcastOf('Viejo')];
    final first = repo();
    now = now.subtract(const Duration(hours: 3));
    await first.fetchTrending(languages: ['es']);
    now = now.add(const Duration(hours: 3));
    api.trendingBy['es|'] = [discoverPodcastOf('Nuevo')];
    final gate = Completer<void>();
    api.trendingGate = gate.future;

    await open(tester, settle: false);
    expect(find.text('Viejo'), findsOneWidget);
    expect(find.text(l10n.discoverUpdatingSaved), findsOneWidget);
    expect(find.textContaining(l10n.discoverUpdatedAgo('3 h')), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.text('Viejo'), findsNothing);
    expect(find.text(l10n.discoverUpdatingSaved), findsNothing);
  });

  testWidgets('loading with no copy: only the plain "Updating…" and a still '
      'placeholder', (tester) async {
    final gate = Completer<void>();
    api.trendingGate = gate.future;
    await open(tester, settle: false);

    expect(find.text(l10n.discoverUpdating), findsOneWidget);
    expect(key('discover-skeleton'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(key('discover-skeleton'), findsNothing);
  });

  testWidgets('offline with a copy: the copy with its age and Try again', (
    tester,
  ) async {
    api.trendingBy['es|'] = [discoverPodcastOf('Viejo')];
    now = now.subtract(const Duration(hours: 3));
    await repo().fetchTrending(languages: ['es']);
    now = now.add(const Duration(hours: 3));
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    await open(tester, network: FakeNetworkStatus(NetworkType.none));

    expect(find.text('Viejo'), findsOneWidget);
    expect(find.text(l10n.discoverOfflineSaved('3 h')), findsOneWidget);
    // The status line and the trending subtitle both say how old it is.
    expect(find.textContaining(l10n.discoverSavedAgo('3 h')), findsNWidgets(2));

    api.failure = null;
    api.trendingBy['es|'] = [discoverPodcastOf('Nuevo')];
    await tester.tap(key('discover-retry'));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.text(l10n.discoverOfflineSaved('3 h')), findsNothing);
  });

  testWidgets('with a connection but a directory that does not answer, the '
      'line says so', (tester) async {
    api.trendingBy['es|'] = [discoverPodcastOf('Viejo')];
    now = now.subtract(const Duration(hours: 3));
    await repo().fetchTrending(languages: ['es']);
    now = now.add(const Duration(hours: 3));
    api.failure = const SearchException(SearchErrorKind.unavailable, '503');
    await open(tester);

    expect(find.text(l10n.discoverDownSaved('3 h')), findsOneWidget);
  });

  testWidgets('offline without a copy: the card, and local search still '
      'there', (tester) async {
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    await open(tester, network: FakeNetworkStatus(NetworkType.none));

    expect(find.text(l10n.discoverUnavailableTitle), findsOneWidget);
    expect(find.text(l10n.discoverUnavailableBody), findsOneWidget);
    expect(key('discover-retry'), findsOneWidget);
    expect(key('search-field'), findsOneWidget);
  });

  testWidgets('typing replaces the shelves with the results and asks no '
      'Discover endpoint; clearing brings them back', (tester) async {
    api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
    final search = FakeSearchRepository([resultOf('Batman')]);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      discover: repo(),
      discovery: local,
      overrides: [
        deviceLanguageProvider.overrideWithValue('es-ES'),
        searchRepositoryProvider.overrideWithValue(search),
      ],
    );
    await openTab(tester, ShellTab.search);
    expect(key('discover-shelves'), findsOneWidget);

    await tester.enterText(key('search-field'), 'bat');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(key('discover-shelves'), findsNothing);
    expect(find.text('Batman'), findsOneWidget);
    // Typing asked nothing of Discover's endpoints.
    expect(api.trendingCalls, hasLength(1));

    await tester.tap(key('search-clear'));
    await tester.pumpAndSettle();
    expect(key('discover-shelves'), findsOneWidget);
  });

  testWidgets('Fragmentos destacados: a clip of a followed podcast, played '
      'from the card without leaving Search', (tester) async {
    final episode = episodeOf(
      'Tordesillas',
      duration: const Duration(minutes: 47),
    );
    final sub = followed('Café', episodes: [episode]);
    local.recentSoundbites = [
      SoundbiteEntry(
        feedUrl: sub.feedUrl,
        guid: episode.guid,
        soundbite: const Soundbite(
          start: Duration(minutes: 12, seconds: 40),
          duration: Duration(seconds: 52),
          title: 'Un mapa',
        ),
      ),
    ];
    await open(tester, subscriptions: [sub]);

    expect(find.text(l10n.discoverHighlights), findsOneWidget);
    expect(find.text('Un mapa'), findsOneWidget);
    expect(find.text('Café · Tordesillas'), findsOneWidget);
    expect(key('soundbite-play-0'), findsOneWidget);
    await tester.tap(key('soundbite-play-0'));
    await tester.pump();
    // Still on Search.
    expect(key('search-field'), findsOneWidget);
  });

  testWidgets('Fragmentos destacados: a clip without a title is named after '
      'its episode, with the podcast as the small line', (tester) async {
    final episode = episodeOf(
      'Tordesillas',
      duration: const Duration(minutes: 47),
    );
    final sub = followed('Café', episodes: [episode]);
    local.recentSoundbites = [
      SoundbiteEntry(
        feedUrl: sub.feedUrl,
        guid: episode.guid,
        soundbite: const Soundbite(
          start: Duration(minutes: 1),
          duration: Duration(seconds: 30),
        ),
      ),
    ];
    await open(tester, subscriptions: [sub]);

    expect(find.text('Episode highlight'), findsNothing);
    expect(find.text('Tordesillas'), findsOneWidget);
    expect(find.text('Café'), findsOneWidget);
  });

  testWidgets('Tráilers: trailer episodes of the followed podcasts', (
    tester,
  ) async {
    final trailer = Episode(
      guid: 'trailer',
      title: 'Avance de la temporada',
      type: EpisodeType.trailer,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/t.mp3')),
      duration: const Duration(minutes: 1, seconds: 48),
    );
    final sub = followed('Café', episodes: [trailer, episodeOf('Normal')]);
    await open(tester, subscriptions: [sub]);

    expect(find.text(l10n.discoverTrailers), findsOneWidget);
    expect(find.text('Avance de la temporada'), findsOneWidget);
    expect(find.text('Normal'), findsNothing);
    expect(
      find.text('${l10n.discoverTrailerOf('Café')} · 1:48'),
      findsOneWidget,
    );
  });

  testWidgets('a trailer row opens the episode actions with a long press and '
      'a right-click', (tester) async {
    final trailer = Episode(
      guid: 'trailer',
      title: 'Avance de la temporada',
      type: EpisodeType.trailer,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/t.mp3')),
    );
    await open(
      tester,
      subscriptions: [
        followed('Café', episodes: [trailer]),
      ],
    );
    await expectEpisodeActions(tester, find.text('Avance de la temporada'));
  });

  testWidgets('a highlight card opens the episode actions with a long press '
      'and a right-click', (tester) async {
    final episode = episodeOf('Tordesillas');
    final sub = followed('Café', episodes: [episode]);
    local.recentSoundbites = [
      SoundbiteEntry(
        feedUrl: sub.feedUrl,
        guid: episode.guid,
        soundbite: const Soundbite(
          start: Duration(minutes: 1),
          duration: Duration(seconds: 30),
          title: 'Un mapa',
        ),
      ),
    ];
    await open(tester, subscriptions: [sub]);
    await expectEpisodeActions(tester, find.text('Un mapa'));
  });

  testWidgets('a Mac-wide window puts Para ti and Tendencias side by side', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1800, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final sub = followed('Café');
    local.categories[sub.feedUrl] = ['History'];
    api.categoryList = [history];
    api.trendingBy['es|'] = [
      discoverPodcastOf('Hoy', categories: [history]),
    ];
    api.trendingBy['es|62'] = api.trendingBy['es|']!;
    await open(tester, subscriptions: [sub]);

    final forYou = tester.getTopLeft(key('discover-for-you'));
    final trending = tester.getTopLeft(key('discover-trending'));
    expect(trending.dx, greaterThan(forYou.dx));
    expect(trending.dy, forYou.dy);
  });

  testWidgets('See all unfolds a shelf in place', (tester) async {
    api.trendingBy['es|'] = [
      for (var i = 0; i < 6; i++) discoverPodcastOf('Show$i'),
    ];
    await open(tester);
    expect(find.text('Show3'), findsOneWidget);
    expect(find.text('Show4'), findsNothing);
    await tester.ensureVisible(key('discover-see-all-trending'));
    await tester.tap(key('discover-see-all-trending'));
    await tester.pumpAndSettle();
    expect(find.text('Show5'), findsOneWidget);
  });

  group('category names in the app language (S2c)', () {
    testWidgets('chips, the trending title and the reason of Para ti say the '
        'category in Spanish; the one the app does not know stays as the '
        'directory spells it; matching stays on the canonical name', (
      tester,
    ) async {
      final es = lookupAppLocalizations(const Locale('es'));
      final sub = followed('Café');
      local.categories[sub.feedUrl] = ['History'];
      const zorp = DiscoverCategory(99, 'Zorp');
      const books = DiscoverCategory(10, 'Arts-Books');
      api.categoryList = [science, zorp, books, history];
      api.trendingBy['es|62'] = [
        discoverPodcastOf('Hoy', categories: [history]),
      ];
      await open(tester, subscriptions: [sub], locale: 'es');

      expect(
        find.descendant(
          of: key('discover-category-62'),
          matching: find.text('Historia'),
        ),
        findsOneWidget,
      );
      expect(find.text('Ciencia'), findsOneWidget);
      expect(find.text('Zorp'), findsOneWidget);
      expect(find.text('Artes · Libros'), findsOneWidget);
      expect(find.text('History'), findsNothing);
      // The category of the library comes first, by its canonical name.
      expect(
        tester.getTopLeft(key('discover-category-62')).dx,
        lessThan(tester.getTopLeft(key('discover-category-77')).dx),
      );
      expect(
        find.textContaining('Porque sigues Café · Historia'),
        findsOneWidget,
      );

      await tester.tap(key('discover-category-62'));
      await tester.pumpAndSettle();
      expect(api.trendingCalls.last, 'es|62');
      expect(find.text('${es.discoverTrending} · Historia'), findsOneWidget);
    });

    testWidgets('in English the names are the directory\'s own', (
      tester,
    ) async {
      final sub = followed('Café');
      local.categories[sub.feedUrl] = ['History'];
      api.categoryList = [history, const DiscoverCategory(10, 'Arts-Books')];
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      await open(tester, subscriptions: [sub]);
      expect(find.text('History'), findsOneWidget);
      expect(find.text('Arts · Books'), findsOneWidget);
    });
  });

  group('Shows nuevos (S2d)', () {
    testWidgets('a shelf of new shows in the device language with Follow, '
        'none of them followed', (tester) async {
      final sub = followed('Café');
      api.newShowsBy['es'] = [
        discoverPodcastOf('Nuevecito'),
        DiscoverPodcast(feedUrl: sub.feedUrl, title: 'Café', language: 'es'),
      ];
      final podcasts = FakePodcastRepository([sub])
        ..result = podcastOf('Nuevecito', episodes: [episodeOf('Pilot')]);
      await open(tester, podcasts: podcasts);

      expect(key('discover-new-shows'), findsOneWidget);
      expect(find.text(l10n.discoverNewShows), findsOneWidget);
      expect(
        key('discover-new-show-https://feeds.example.com/nuevecito.xml'),
        findsOneWidget,
      );
      expect(find.text('Café'), findsNothing);

      await tester.tap(
        find.descendant(
          of: key('discover-new-show-https://feeds.example.com/nuevecito.xml'),
          matching: find.widgetWithText(OutlinedButton, l10n.searchFollow),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        podcasts.subscribeCalls.single.feedUrl,
        Uri.parse('https://feeds.example.com/nuevecito.xml'),
      );
    });

    testWidgets('choosing a language asks the new shows of that language', (
      tester,
    ) async {
      final sub = followed('Café');
      api.newShowsBy['en,es'] = [discoverPodcastOf('Nuevecito')];
      api.newShowsBy['en'] = [discoverPodcastOf('Freshly', language: 'en')];
      final other = Podcast(
        feedUrl: Uri.parse('https://example.com/en.xml'),
        title: 'English one',
        language: 'en',
      );
      await open(tester, subscriptions: [sub, other]);
      expect(find.text('Nuevecito'), findsOneWidget);
      await tester.tap(key('discover-language-en'));
      await tester.pumpAndSettle();
      expect(find.text('Freshly'), findsOneWidget);
      expect(find.text('Nuevecito'), findsNothing);
    });

    testWidgets('no new shows, no shelf', (tester) async {
      await open(tester, subscriptions: [followed('Café')]);
      expect(key('discover-new-shows'), findsNothing);
    });
  });

  group('category chips live in the Trending shelf (A1-A4)', () {
    setUp(() {
      api.categoryList = [history, science];
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      api.trendingBy['es|62'] = [
        discoverPodcastOf('Antiguo', categories: [history]),
      ];
      api.newShowsBy['es'] = [discoverPodcastOf('Nuevecito')];
    });

    testWidgets('the chips sit under the Trending title, not at the top '
        'above the shelves', (tester) async {
      await open(tester, subscriptions: [followed('Café')]);

      final title = find.text(l10n.discoverTrending);
      final chips = key('discover-category-all');
      expect(chips, findsOneWidget);
      expect(
        tester.getTopLeft(chips).dy,
        greaterThan(tester.getBottomLeft(title).dy),
      );
      // Under the Trending title and above its first row.
      expect(
        tester.getBottomLeft(chips).dy,
        lessThanOrEqualTo(
          tester
              .getTopLeft(
                key('discover-trending-https://feeds.example.com/hoy.xml'),
              )
              .dy,
        ),
      );
      // Not at the top: the language row stays there, above Trending.
      expect(
        tester.getTopLeft(key('discover-languages')).dy,
        lessThan(tester.getTopLeft(title).dy),
      );
      // Inside the Trending shelf, and New shows is below it (stacked).
      expect(
        find.descendant(
          of: key('discover-trending'),
          matching: key('discover-category-62'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(chips).dy,
        lessThan(tester.getTopLeft(key('discover-new-shows')).dy),
      );
    });

    testWidgets('a chip reloads Trending only: New shows is not asked again', (
      tester,
    ) async {
      await open(tester, subscriptions: [followed('Café')]);
      final newShowsAsked = api.newShowsCalls.length;

      await tester.ensureVisible(key('discover-category-62'));
      await tester.tap(key('discover-category-62'));
      await tester.pumpAndSettle();

      expect(api.trendingCalls.last, 'es|62');
      expect(find.text('Antiguo'), findsOneWidget);
      expect(find.text('Nuevecito'), findsOneWidget);
      expect(api.newShowsCalls.length, newShowsAsked);
    });

    testWidgets('the chips stay when Trending of a category is empty, and '
        'All brings it back', (tester) async {
      await open(tester, subscriptions: [followed('Café')]);

      await tester.ensureVisible(key('discover-category-77'));
      await tester.tap(key('discover-category-77'));
      await tester.pumpAndSettle();

      expect(api.trendingCalls.last, 'es|77');
      expect(find.text('Hoy'), findsNothing);
      expect(key('discover-category-all'), findsOneWidget);
      expect(find.text('${l10n.discoverTrending} · Science'), findsOneWidget);

      await tester.tap(key('discover-category-all'));
      await tester.pumpAndSettle();
      expect(find.text('Hoy'), findsOneWidget);
    });

    testWidgets('an empty answer shows the title, the chips and one muted '
        'line, not "Updated"', (tester) async {
      await open(tester, subscriptions: [followed('Café')]);

      await tester.ensureVisible(key('discover-category-77'));
      await tester.tap(key('discover-category-77'));
      await tester.pumpAndSettle();

      expect(find.text('${l10n.discoverTrending} · Science'), findsOneWidget);
      expect(key('discover-category-all'), findsOneWidget);
      expect(
        find.descendant(
          of: key('discover-trending'),
          matching: find.text(l10n.discoverTrendingEmpty),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('discover-trending'),
          matching: find.textContaining('Updated'),
        ),
        findsNothing,
      );
      // Not stored as a fresh copy: the next ask goes to the directory again.
      final asked = api.trendingCalls.where((c) => c == 'es|77').length;
      await tester.tap(key('discover-category-all'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('discover-category-77'));
      await tester.tap(key('discover-category-77'));
      await tester.pumpAndSettle();
      expect(api.trendingCalls.where((c) => c == 'es|77').length, asked + 1);
    });

    testWidgets('with All and an empty answer the chips are still reachable', (
      tester,
    ) async {
      api.trendingBy['es|'] = [];
      await open(tester, subscriptions: [followed('Café')]);

      expect(find.text(l10n.discoverTrendingEmpty), findsOneWidget);
      expect(key('discover-category-62'), findsOneWidget);
    });

    group('no jumps while a category loads', () {
      Finder rowOf(String title) => key(
        'discover-trending-https://feeds.example.com/'
        '${title.toLowerCase()}.xml',
      );

      testWidgets('the shelf keeps its height; the previous rows stay '
          'dimmed and ignore taps; the answer replaces them in place', (
        tester,
      ) async {
        await open(tester, subscriptions: [followed('Café')]);
        final before = tester.getSize(key('discover-trending')).height;
        final scrollable = find.byType(Scrollable).first;
        await tester.ensureVisible(key('discover-category-62'));
        await tester.pumpAndSettle();
        final pixels = tester
            .state<ScrollableState>(scrollable)
            .position
            .pixels;
        final shelfTop = tester.getTopLeft(key('discover-trending')).dy;

        final gate = Completer<void>();
        api.trendingGate = gate.future;
        await tester.tap(key('discover-category-62'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Loading: same height and position, old row dimmed and inert.
        expect(tester.getSize(key('discover-trending')).height, before);
        expect(tester.getTopLeft(key('discover-trending')).dy, shelfTop);
        expect(find.text('Hoy'), findsOneWidget);
        expect(key('discover-trending-loading'), findsOneWidget);
        final opacity = tester.widget<Opacity>(
          find.ancestor(of: rowOf('Hoy'), matching: find.byType(Opacity)).first,
        );
        expect(opacity.opacity, lessThan(1));
        expect(
          tester
              .widget<IgnorePointer>(
                find
                    .ancestor(
                      of: rowOf('Hoy'),
                      matching: find.byType(IgnorePointer),
                    )
                    .first,
              )
              .ignoring,
          isTrue,
        );
        expect(find.text(l10n.discoverUpdatingSaved), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('Hoy'), findsNothing);
        expect(find.text('Antiguo'), findsOneWidget);
        expect(key('discover-trending-loading'), findsNothing);
        expect(tester.getSize(key('discover-trending')).height, before);
        expect(
          tester.state<ScrollableState>(scrollable).position.pixels,
          pixels,
        );
      });

      testWidgets('a failure removes the previous selection\'s rows: only '
          'the error, Retry and the chips remain', (tester) async {
        await open(tester, subscriptions: [followed('Café')]);
        final gate = Completer<void>();
        api.trendingGate = gate.future;
        api.failure = const SearchException(SearchErrorKind.unavailable, 'x');
        await tester.ensureVisible(key('discover-category-62'));
        await tester.tap(key('discover-category-62'));
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();

        expect(find.text('Hoy'), findsNothing);
        expect(key('discover-trending-loading'), findsNothing);
        expect(key('discover-retry'), findsOneWidget);
        expect(key('discover-category-all'), findsOneWidget);
        expect(
          find.textContaining('${l10n.discoverTrending} · '),
          findsOneWidget,
        );

        api.failure = null;
        await tester.ensureVisible(key('discover-retry'));
        await tester.tap(key('discover-retry'));
        await tester.pumpAndSettle();
        expect(find.text('Antiguo'), findsOneWidget);
      });

      testWidgets('a failure keeps the selection\'s own cached copy', (
        tester,
      ) async {
        api.trendingBy['es|62'] = [
          discoverPodcastOf('Antiguo', categories: [history]),
        ];
        now = now.subtract(const Duration(hours: 3));
        await repo().fetchTrending(languages: ['es'], category: 62);
        now = now.add(const Duration(hours: 3));
        await open(tester, subscriptions: [followed('Café')]);

        api.failure = const SearchException(SearchErrorKind.unavailable, 'x');
        await tester.ensureVisible(key('discover-category-62'));
        await tester.tap(key('discover-category-62'));
        await tester.pumpAndSettle();

        expect(find.text('Antiguo'), findsOneWidget);
        expect(find.text('Hoy'), findsNothing);
        expect(key('discover-retry'), findsOneWidget);
      });
    });

    testWidgets('an empty entry left fresh by the old build is asked again '
        'on the first open', (tester) async {
      cache.values['trending|es|'] =
          '{"at":"${now.toIso8601String()}","data":[]}';
      await open(tester, subscriptions: [followed('Café')]);

      expect(api.trendingCalls, contains('es|'));
      expect(find.text('Hoy'), findsOneWidget);
    });

    testWidgets('the chips stay when the trending ask of a category fails', (
      tester,
    ) async {
      await open(tester, subscriptions: [followed('Café')]);

      api.failure = const SearchException(SearchErrorKind.unavailable, 'down');
      await tester.ensureVisible(key('discover-category-62'));
      await tester.tap(key('discover-category-62'));
      await tester.pumpAndSettle();

      expect(key('discover-category-all'), findsOneWidget);
      api.failure = null;
      await tester.tap(key('discover-category-all'));
      await tester.pumpAndSettle();
      expect(find.text('Hoy'), findsOneWidget);
    });

    testWidgets('changing a chip does not scroll the page', (tester) async {
      await open(tester, subscriptions: [followed('Café')]);
      final scrollable = find.byType(Scrollable).first;
      await tester.ensureVisible(key('discover-category-62'));
      await tester.pumpAndSettle();
      final before = tester.state<ScrollableState>(scrollable).position.pixels;
      final y = tester.getTopLeft(key('discover-category-62')).dy;

      await tester.tap(key('discover-category-62'));
      await tester.pumpAndSettle();

      expect(tester.state<ScrollableState>(scrollable).position.pixels, before);
      expect(tester.getTopLeft(key('discover-category-62')).dy, y);
    });
  });
}
