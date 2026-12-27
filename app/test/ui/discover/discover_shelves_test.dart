import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discover_categories.dart';
import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/domain/discovery.dart' show SoundbiteEntry;
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_discover.dart';
import '../../support/fake_discovery_repository.dart';
import '../../support/fake_network_status.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/fake_search_repository.dart';
import '../../support/pump_app.dart';

/// The Search tab before typing (design `02-explorar-primero`): the category
/// grid and Radio from the app, the shelves from the device cache, the
/// directory after, and the states between.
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
    MemoryLibrarySectionStore? sectionStore,
  }) async {
    await pumpApp(
      tester,
      podcasts ?? FakePodcastRepository(subscriptions),
      locale: locale,
      discover: repo(),
      discovery: local,
      network: network,
      librarySectionStore: sectionStore,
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

  /// Three followed podcasts in three categories, each with trending podcasts:
  /// Para ti gets two from each (the most one source may give).
  List<Podcast> threeSources() {
    final subs = [followed('Café'), followed('Cosmos'), followed('Risas')];
    local.categories[subs[0].feedUrl] = ['History'];
    local.categories[subs[1].feedUrl] = ['Science'];
    local.categories[subs[2].feedUrl] = ['Comedy'];
    api.categoryList = [history, science, comedy];
    for (final c in [history, science, comedy]) {
      api.trendingBy['es|${c.id}'] = [
        for (var i = 0; i < 3; i++)
          discoverPodcastOf('${c.name}$i', categories: [c]),
      ];
    }
    return subs;
  }

  /// A phone in portrait (the test window is a bit wider by default).
  void phone(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  setUp(() {
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    local = FakeDiscoveryRepository();
    now = DateTime.utc(2026, 12, 2, 12);
  });

  group('Explore: Radio and the bundled categories', () {
    testWidgets('the grid shows with no directory at all: offline, nothing '
        'saved, the card says so and the categories stay', (tester) async {
      api.failure = const SearchException(SearchErrorKind.network, 'down');
      await open(tester, network: FakeNetworkStatus(NetworkType.none));

      expect(key('discover-explore'), findsOneWidget);
      expect(find.text(l10n.discoverExploreTitle), findsOneWidget);
      expect(key('discover-radio'), findsOneWidget);
      for (final c in DiscoverRootCategory.values.take(8)) {
        expect(key('discover-root-${c.id}'), findsOneWidget);
      }
      expect(find.text('History'), findsOneWidget);
      expect(key('discover-unavailable'), findsOneWidget);
    });

    testWidgets('a build without a server still shows Radio and the grid', (
      tester,
    ) async {
      api.failure = const SearchException(
        SearchErrorKind.notConfigured,
        'no server',
      );
      await open(tester);

      expect(key('discover-radio'), findsOneWidget);
      expect(key('discover-root-28'), findsOneWidget);
      expect(key('discover-unavailable'), findsNothing);
    });

    testWidgets('Radio is the first, full-width card, above the tiles', (
      tester,
    ) async {
      await open(tester);

      final radio = tester.getRect(key('discover-radio'));
      final first = tester.getRect(key('discover-root-28'));
      expect(radio.bottom, lessThanOrEqualTo(first.top));
      expect(radio.width, greaterThan(first.width * 1.8));
      expect(find.text(l10n.librarySectionRadio), findsOneWidget);
      expect(find.text(l10n.discoverRadioSubtitle), findsOneWidget);
    });

    testWidgets('Radio opens Library > Radio', (tester) async {
      final store = MemoryLibrarySectionStore();
      await open(tester, sectionStore: store);

      await tester.tap(key('discover-radio'));
      await tester.pumpAndSettle();

      expect(store.writes, [LibrarySection.radio]);
      expect(key('radio-featured-header'), findsOneWidget);
      expect(key('search-field'), findsNothing);
    });

    testWidgets('on a phone: two columns, eight categories and "See all 17"; '
        'it unfolds the rest in place and folds again', (tester) async {
      phone(tester);
      await open(tester);

      final one = tester.getTopLeft(key('discover-root-28'));
      final two = tester.getTopLeft(key('discover-root-67'));
      final three = tester.getTopLeft(key('discover-root-77'));
      expect(two.dy, one.dy);
      expect(two.dx, greaterThan(one.dx));
      expect(three.dy, greaterThan(one.dy));
      expect(key('discover-root-86'), findsOneWidget); // eighth: Sports
      expect(key('discover-root-20'), findsOneWidget);
      expect(key('discover-root-26'), findsNothing); // Fiction: folded
      expect(find.text(l10n.discoverSeeAllCategories(17)), findsOneWidget);

      await tester.ensureVisible(key('discover-see-all-categories'));
      await tester.pumpAndSettle();
      await tester.tap(key('discover-see-all-categories'));
      await tester.pumpAndSettle();
      for (final c in DiscoverRootCategory.values) {
        expect(key('discover-root-${c.id}'), findsOneWidget);
      }
      expect(find.text(l10n.discoverSeeLess), findsOneWidget);

      await tester.ensureVisible(key('discover-see-all-categories'));
      await tester.pumpAndSettle();
      await tester.tap(key('discover-see-all-categories'));
      await tester.pumpAndSettle();
      expect(key('discover-root-26'), findsNothing);
    });

    testWidgets('the names come from the app language; Kids and Religion '
        'are not offered (D38)', (tester) async {
      final es = lookupAppLocalizations(const Locale('es'));
      await open(tester, locale: 'es');

      for (final name in [
        'Historia',
        'Ciencia',
        'Sociedad y cultura',
        'Tecnología',
        'Artes',
        'Comedia',
        'Deportes',
        'Educación',
      ]) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text(es.discoverSeeAllCategories(17)), findsOneWidget);
      expect(find.text('Ver las 17 categorías'), findsOneWidget);
      expect(
        DiscoverRootCategory.values.map((c) => c.id),
        isNot(anyOf(contains(36), contains(65))),
      );
    });

    testWidgets('the categories of the podcasts the user follows come first, '
        'with their icon in the text colour', (tester) async {
      final sub = followed('Café');
      local.categories[sub.feedUrl] = ['Technology', 'Arts-Books'];
      await open(tester, subscriptions: [sub]);

      final tech = tester.getTopLeft(key('discover-root-102'));
      final arts = tester.getTopLeft(key('discover-root-1'));
      final history = tester.getTopLeft(key('discover-root-28'));
      // Technology and Arts first (default order among themselves), then the
      // rest as usual.
      expect(tech.dy, lessThanOrEqualTo(arts.dy));
      expect(tech.dx, lessThan(arts.dx));
      expect(arts.dy, lessThanOrEqualTo(history.dy));
      final colors = BhcColors.of(tester.element(key('discover-root-102')));
      Color iconColor(String k) => tester
          .widget<Icon>(
            find.descendant(of: key(k), matching: find.byType(Icon)),
          )
          .color!;
      expect(iconColor('discover-root-102'), colors.text);
      expect(iconColor('discover-root-28'), colors.muted);
    });

    testWidgets('a tile opens the screen of that category, asking its Podcast '
        'Index id in the chosen language', (tester) async {
      api.trendingBy['es|28'] = [discoverPodcastOf('Antiguo')];
      await open(tester);

      await tester.tap(key('discover-root-28'));
      await tester.pumpAndSettle();

      expect(key('discover-category-screen'), findsOneWidget);
      expect(
        tester.widget<Text>(key('discover-category-title')).data,
        'History',
      );
      expect(api.trendingCalls.last, 'es|28');
      expect(find.text('Antiguo'), findsOneWidget);
    });
  });

  group('Clips and trailers are not on Discover', () {
    testWidgets('a followed podcast with a clip and a trailer shows neither '
        'shelf', (tester) async {
      final episode = episodeOf('Tordesillas');
      final trailer = Episode(
        guid: 'trailer',
        title: 'Avance de la temporada',
        type: EpisodeType.trailer,
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/t.mp3')),
      );
      final sub = followed('Café', episodes: [episode, trailer]);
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

      expect(key('discover-explore'), findsOneWidget);
      expect(key('discover-highlights'), findsNothing);
      expect(key('discover-trailers'), findsNothing);
      expect(find.text('Un mapa'), findsNothing);
      expect(find.text('Avance de la temporada'), findsNothing);
    });
  });

  testWidgets('Para ti is a strip of covers; its reason shows under See all, '
      'and Trending says how old it is; followed podcasts are in neither', (
    tester,
  ) async {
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
    // Para ti asks the trending of the library's own categories.
    api.trendingBy['es|62'] = api.trendingBy['es|']!;
    await open(tester, subscriptions: [sub]);

    expect(key('discover-for-you'), findsOneWidget);
    expect(find.text(l10n.discoverForYouSubtitle), findsOneWidget);
    expect(
      key('discover-for-you-tile-https://feeds.example.com/hoy.xml'),
      findsOneWidget,
    );
    // The strip has no room for the reason, nor a Follow button.
    expect(find.textContaining('Because you follow'), findsNothing);
    expect(
      find.descendant(
        of: key('discover-for-you'),
        matching: find.text(l10n.searchFollow),
      ),
      findsNothing,
    );
    expect(find.text(l10n.discoverTrending), findsOneWidget);
    expect(find.text(l10n.discoverUpdatedAgo('1 min')), findsOneWidget);
    expect(
      key('discover-trending-https://feeds.example.com/fisica.xml'),
      findsOneWidget,
    );
    // Hoy is in both (the cover and the row); Café, followed, in neither.
    expect(find.text('Hoy'), findsNWidgets(2));
    expect(find.text('Café'), findsNothing);
    expect(key('discover-no-subs'), findsNothing);

    await tester.ensureVisible(key('discover-see-all-for-you'));
    await tester.tap(key('discover-see-all-for-you'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: key('discover-for-you-https://feeds.example.com/hoy.xml'),
        matching: find.textContaining('Because you follow Café · History'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining(', Español'), findsOneWidget);
    expect(
      key('discover-for-you-tile-https://feeds.example.com/hoy.xml'),
      findsNothing,
    );
  });

  testWidgets('the strip shows four covers on a phone and a cover opens the '
      'preview', (tester) async {
    final podcasts = FakePodcastRepository(threeSources())
      ..result = podcastOf('History0', episodes: [episodeOf('Pilot')]);
    await open(tester, podcasts: podcasts);

    final tiles = find.descendant(
      of: key('discover-for-you-strip'),
      matching: find.byType(InkWell),
    );
    expect(tiles, findsNWidgets(4));

    await tester.tap(tiles.first);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastPreviewScreen), findsOneWidget);
  });

  testWidgets('the language menu: All first, then the languages; choosing '
      'one asks trending and the new shows in it', (tester) async {
    final sub = followed('Café');
    final other = Podcast(
      feedUrl: Uri.parse('https://example.com/en.xml'),
      title: 'English one',
      language: 'en',
    );
    api.trendingBy['en,es|'] = [discoverPodcastOf('Hoy')];
    api.trendingBy['en|'] = [discoverPodcastOf('Freshly', language: 'en')];
    api.newShowsBy['en'] = [discoverPodcastOf('Nuevo', language: 'en')];
    await open(tester, subscriptions: [sub, other]);

    expect(
      tester.widget<Text>(key('discover-language-current')).data,
      l10n.discoverLanguageAll,
    );
    await tester.ensureVisible(key('discover-language-menu'));
    await tester.tap(key('discover-language-menu'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(key('discover-language-all')).dy,
      lessThan(tester.getTopLeft(key('discover-language-es')).dy),
    );
    expect(find.text('Español'), findsOneWidget);
    await tester.tap(key('discover-language-en'));
    await tester.pumpAndSettle();

    expect(api.trendingCalls.last, 'en|');
    expect(find.text('${l10n.discoverTrending} · English'), findsOneWidget);
    expect(find.text('Freshly'), findsOneWidget);
    expect(find.text('Nuevo'), findsOneWidget);
    expect(
      tester.widget<Text>(key('discover-language-current')).data,
      'English',
    );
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

  testWidgets(
    'a Mac-wide window: Para ti across the width with up to eight '
    'covers (four on a phone); the grid (three columns) at the start, the lists at the end',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1800, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final subs = threeSources();
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      api.newShowsBy['es'] = [discoverPodcastOf('Nuevecito')];
      await open(tester, subscriptions: subs);

      final forYou = tester.getRect(key('discover-for-you'));
      final explore = tester.getRect(key('discover-explore'));
      final trending = tester.getRect(key('discover-trending'));
      // Para ti on top, over both columns.
      expect(forYou.bottom, lessThanOrEqualTo(explore.top));
      expect(forYou.bottom, lessThanOrEqualTo(trending.top));
      expect(forYou.width, greaterThan(explore.width * 1.8));
      // Grid at the start, lists at the end, side by side.
      expect(trending.left, greaterThan(explore.left));
      expect(trending.top, explore.top);
      expect(tester.getTopLeft(key('discover-new-shows')).dx, trending.left);
      // More than the phone's four covers (all six Para ti has), three columns
      // of tiles.
      expect(
        find.descendant(
          of: key('discover-for-you-strip'),
          matching: find.byType(InkWell),
        ),
        findsNWidgets(6),
      );
      final first = tester.getTopLeft(key('discover-root-28'));
      expect(tester.getTopLeft(key('discover-root-67')).dy, first.dy);
      // Followed first: History, Science and Comedy.
      expect(tester.getTopLeft(key('discover-root-16')).dy, first.dy);
      expect(
        tester.getTopLeft(key('discover-root-77')).dy,
        greaterThan(first.dy),
      );
      // Twelve tiles before "See all 17".
      expect(key('discover-root-9'), findsOneWidget);
      expect(key('discover-root-29'), findsNothing);
    },
  );

  testWidgets('See all unfolds a list in place: three rows before', (
    tester,
  ) async {
    api.trendingBy['es|'] = [
      for (var i = 0; i < 6; i++) discoverPodcastOf('Show$i'),
    ];
    await open(tester);
    expect(find.text('Show2'), findsOneWidget);
    expect(find.text('Show3'), findsNothing);
    await tester.ensureVisible(key('discover-see-all-trending'));
    await tester.tap(key('discover-see-all-trending'));
    await tester.pumpAndSettle();
    expect(find.text('Show5'), findsOneWidget);
  });

  testWidgets('the reason of Para ti names the category in Spanish', (
    tester,
  ) async {
    final sub = followed('Café');
    local.categories[sub.feedUrl] = ['History'];
    api.categoryList = [history];
    api.trendingBy['es|62'] = [
      discoverPodcastOf('Hoy', categories: [history]),
    ];
    await open(tester, subscriptions: [sub], locale: 'es');

    await tester.ensureVisible(key('discover-see-all-for-you'));
    await tester.tap(key('discover-see-all-for-you'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Porque sigues Café · Historia'),
      findsOneWidget,
    );
  });

  group('Shows nuevos (S2d)', () {
    testWidgets('a list of new shows in the device language with Follow, '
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

    testWidgets('no new shows, no list', (tester) async {
      await open(tester, subscriptions: [followed('Café')]);
      expect(key('discover-new-shows'), findsNothing);
    });
  });

  group('Trending follows the language menu (no chips)', () {
    late Podcast sub;
    late Podcast other;

    setUp(() {
      sub = followed('Café');
      other = Podcast(
        feedUrl: Uri.parse('https://example.com/en.xml'),
        title: 'English one',
        language: 'en',
      );
      api.trendingBy['en,es|'] = [discoverPodcastOf('Hoy')];
      api.trendingBy['en|'] = [discoverPodcastOf('Antiguo', language: 'en')];
    });

    Future<void> chooseEnglish(WidgetTester tester) async {
      await tester.ensureVisible(key('discover-language-menu'));
      await tester.tap(key('discover-language-menu'));
      await tester.pumpAndSettle();
      await tester.tap(key('discover-language-en'));
    }

    Finder rowOf(String title) => key(
      'discover-trending-https://feeds.example.com/'
      '${title.toLowerCase()}.xml',
    );

    testWidgets('there are no category chips on Discover', (tester) async {
      api.categoryList = [history, science];
      await open(tester, subscriptions: [sub, other]);
      expect(key('discover-category-all'), findsNothing);
      expect(key('discover-category-62'), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);
    });

    testWidgets('the list keeps its height; the previous rows stay dimmed '
        'and ignore taps; the answer replaces them in place', (tester) async {
      await open(tester, subscriptions: [sub, other]);
      final before = tester.getSize(key('discover-trending')).height;
      final top = tester.getTopLeft(key('discover-trending')).dy;

      final gate = Completer<void>();
      api.trendingGate = gate.future;
      await chooseEnglish(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.getSize(key('discover-trending')).height, before);
      expect(tester.getTopLeft(key('discover-trending')).dy, top);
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
    });

    testWidgets('a failure removes the previous language\'s rows: only the '
        'error and Retry remain, and Retry brings the list', (tester) async {
      await open(tester, subscriptions: [sub, other]);
      final gate = Completer<void>();
      api.trendingGate = gate.future;
      api.failure = const SearchException(SearchErrorKind.unavailable, 'x');
      await chooseEnglish(tester);
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Hoy'), findsNothing);
      expect(key('discover-trending-loading'), findsNothing);
      expect(key('discover-retry'), findsOneWidget);
      // Radio and the grid stay.
      expect(key('discover-radio'), findsOneWidget);
      expect(key('discover-root-28'), findsOneWidget);

      api.failure = null;
      await tester.ensureVisible(key('discover-retry'));
      await tester.tap(key('discover-retry'));
      await tester.pumpAndSettle();
      expect(find.text('Antiguo'), findsOneWidget);
    });

    testWidgets('a failure keeps the language\'s own cached copy', (
      tester,
    ) async {
      now = now.subtract(const Duration(hours: 3));
      await repo().fetchTrending(languages: ['en']);
      now = now.add(const Duration(hours: 3));
      await open(tester, subscriptions: [sub, other]);

      api.failure = const SearchException(SearchErrorKind.unavailable, 'x');
      await chooseEnglish(tester);
      await tester.pumpAndSettle();

      expect(find.text('Antiguo'), findsOneWidget);
      expect(find.text('Hoy'), findsNothing);
      expect(key('discover-retry'), findsOneWidget);
    });

    testWidgets('an empty answer shows one muted line, not "Updated"', (
      tester,
    ) async {
      api.trendingBy['en,es|'] = [];
      await open(tester, subscriptions: [sub, other]);

      expect(find.text(l10n.discoverTrendingEmpty), findsOneWidget);
      expect(find.textContaining('Updated'), findsNothing);
      expect(key('discover-root-28'), findsOneWidget);
    });
  });

  testWidgets('an empty entry left fresh by the old build is asked again on '
      'the first open', (tester) async {
    cache.values['trending|es|'] =
        '{"at":"${now.toIso8601String()}","data":[]}';
    api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
    await open(tester, subscriptions: [followed('Café')]);

    expect(api.trendingCalls, contains('es|'));
    expect(find.text('Hoy'), findsOneWidget);
  });
}
