import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discover_ranking.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_discover.dart';
import '../support/fake_discovery_repository.dart';

/// The state behind the Discover shelves: languages, categories, trending
/// from the device cache first and the directory after, "Para ti".
Podcast followed(String title, {String? language = 'es'}) => Podcast(
  feedUrl: Uri.parse('https://feeds.example.com/${title.toLowerCase()}.xml'),
  title: title,
  language: language,
);

void main() {
  late FakeDiscoverApi api;
  late MemoryDiscoverCache cache;
  late FakeDiscoveryRepository local;
  late DateTime now;
  late List<Podcast> subscriptions;
  late String device;

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        discoverRepositoryProvider.overrideWithValue(
          DiscoverRepository(api: api, cache: cache, now: () => now),
        ),
        discoveryRepositoryProvider.overrideWithValue(local),
        subscriptionsProvider.overrideWith(
          (ref) => Stream.value(subscriptions),
        ),
        deviceLanguageProvider.overrideWithValue(device),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    local = FakeDiscoveryRepository();
    now = DateTime.utc(2026, 12, 2, 12);
    subscriptions = [];
    device = 'es-ES';
  });

  Future<DiscoverState> opened(ProviderContainer c) async {
    final controller = c.read(discoverControllerProvider.notifier);
    await controller.open();
    return c.read(discoverControllerProvider);
  }

  test('without subscriptions: no Para ti, trending in the device language '
      'and the device language is the only option', () async {
    api.trendingBy['es|'] = [discoverPodcastOf('Hoy', score: 5)];
    api.categoryList = [history, science];
    final state = await opened(container());
    expect(state.hasSubscriptions, isFalse);
    expect(state.languages, ['es']);
    expect(state.language, 'es');
    expect(state.trending!.value.map((p) => p.title), ['Hoy']);
    expect(state.forYou, isEmpty);
    expect(state.categories.map((c) => c.name), ['History', 'Science']);
    expect(state.refreshing, isFalse);
    expect(state.error, isNull);
    expect(api.trendingCalls, ['es|']);
  });

  test('with subscriptions: Todos first, the device language then the most '
      'followed, at most three', () async {
    subscriptions = [
      followed('A', language: 'ca'),
      followed('B', language: 'ca-ES'),
      followed('C', language: 'en-US'),
      followed('D', language: 'fr'),
      followed('E', language: null),
    ];
    final state = await opened(container());
    expect(state.languages, ['es', 'ca', 'en']);
    expect(state.language, isNull);
    expect(api.trendingCalls, ['ca,en,es|']);
  });

  test('Todos asks trending with the languages of the library, cached under '
      'them; with none known it asks with no language', () async {
    subscriptions = [followed('A', language: 'ca')];
    api.trendingBy['ca,es|'] = [discoverPodcastOf('Mix')];
    final state = await opened(container());
    expect(state.language, isNull);
    expect(api.trendingCalls, ['ca,es|']);
    expect(state.trending!.value.single.title, 'Mix');

    final again = await opened(container());
    expect(api.trendingCalls, hasLength(1), reason: 'cached under ca,es');
    expect(again.trending!.value.single.title, 'Mix');

    device = '';
    subscriptions = [];
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    await opened(container());
    expect(api.trendingCalls, ['|']);
  });

  test('cached trending shows at once; older than 1 h it is also refreshed, '
      'younger it is not asked at all', () async {
    final first = container();
    api.trendingBy['es|'] = [discoverPodcastOf('Old')];
    await opened(first);
    expect(api.trendingCalls, hasLength(1));

    now = now.add(const Duration(minutes: 30));
    api.trendingBy['es|'] = [discoverPodcastOf('New')];
    var state = await opened(container());
    expect(api.trendingCalls, hasLength(1), reason: 'under an hour');
    expect(state.trending!.value.single.title, 'Old');

    now = now.add(const Duration(minutes: 40));
    final c = container();
    final controller = c.read(discoverControllerProvider.notifier);
    final seen = <List<String>?>[];
    c.listen(discoverControllerProvider, (_, s) {
      seen.add(s.trending?.value.map((p) => p.title).toList());
    });
    await controller.open();
    state = c.read(discoverControllerProvider);
    expect(api.trendingCalls, hasLength(2));
    expect(state.trending!.value.single.title, 'New');
    expect(seen.firstWhere((t) => t != null), [
      'Old',
    ], reason: 'the copy was shown before the answer');
  });

  test('offline with a copy keeps it and reports the failure; retry asks '
      'again', () async {
    api.trendingBy['es|'] = [discoverPodcastOf('Old')];
    await opened(container());
    now = now.add(const Duration(hours: 3));
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    final c = container();
    final state = await opened(c);
    expect(state.trending!.value.single.title, 'Old');
    expect(state.error, SearchErrorKind.network);
    expect(state.refreshing, isFalse);

    api.failure = null;
    api.trendingBy['es|'] = [discoverPodcastOf('Back')];
    await c.read(discoverControllerProvider.notifier).retry();
    final after = c.read(discoverControllerProvider);
    expect(after.error, isNull);
    expect(after.trending!.value.single.title, 'Back');
  });

  test('offline without a copy has no trending and the failure', () async {
    api.failure = const SearchException(SearchErrorKind.timeout, 'slow');
    final state = await opened(container());
    expect(state.trending, isNull);
    expect(state.error, SearchErrorKind.timeout);
    expect(state.available, isTrue);
  });

  test('a copy older than 24 h is not shown', () async {
    api.trendingBy['es|'] = [discoverPodcastOf('Old')];
    await opened(container());
    now = now.add(const Duration(hours: 25));
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    final state = await opened(container());
    expect(state.trending, isNull);
  });

  test('a server that is not configured makes Discover unavailable without '
      'an error', () async {
    api.failure = const SearchException(SearchErrorKind.notConfigured, 'none');
    final state = await opened(container());
    expect(state.available, isFalse);
    expect(state.error, isNull);
  });

  test('categories are cached for 7 days; a failed fetch keeps them', () async {
    api.categoryList = [history];
    await opened(container());
    now = now.add(const Duration(days: 3));
    api.categoryList = [science];
    var state = await opened(container());
    expect(api.categoryCalls, 1);
    expect(state.categories.single.name, 'History');

    now = now.add(const Duration(days: 5));
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    state = await opened(container());
    expect(state.categories, isEmpty, reason: 'expired and not reachable');
  });

  test('after an empty or failed categories answer, opening again asks '
      'again and shows the chips', () async {
    api.categoryList = [];
    var state = await opened(container());
    expect(state.categories, isEmpty);

    api.failure = const SearchException(SearchErrorKind.network, 'down');
    state = await opened(container());
    expect(state.categories, isEmpty);
    expect(api.categoryCalls, 2);

    api.failure = null;
    api.categoryList = [history, science];
    state = await opened(container());
    expect(api.categoryCalls, 3);
    expect(state.categories.map((c) => c.name), ['History', 'Science']);
  });

  test('choosing a language or a category asks that trending; the choice '
      'keeps across open', () async {
    subscriptions = [followed('A', language: 'ca')];
    api.trendingBy['ca|'] = [discoverPodcastOf('Cat')];
    api.trendingBy['ca|62'] = [discoverPodcastOf('CatHistory')];
    final c = container();
    await opened(c);
    final controller = c.read(discoverControllerProvider.notifier);
    await controller.selectLanguage('ca');
    expect(
      c.read(discoverControllerProvider).trending!.value.single.title,
      'Cat',
    );
    await controller.selectCategory(62);
    var state = c.read(discoverControllerProvider);
    expect(state.category, 62);
    expect(state.trending!.value.single.title, 'CatHistory');

    await controller.open();
    state = c.read(discoverControllerProvider);
    expect(state.language, 'ca');
    expect(state.category, 62);
    await controller.selectCategory(null);
    expect(c.read(discoverControllerProvider).category, isNull);
  });

  test('Para ti ranks trending by what the subscriptions share, never a '
      'followed podcast, each explained', () async {
    final cafe = followed('Café');
    subscriptions = [cafe];
    local.categories[cafe.feedUrl] = ['History'];
    api.categoryList = [history, science];
    api.trendingBy['es|62'] = [
      discoverPodcastOf('Hoy', categories: [history], score: 9),
      discoverPodcastOf('Física', categories: [science], score: 99),
      discoverPodcastOf('Café', categories: [history], score: 50),
    ];
    final state = await opened(container());
    expect(state.forYou.map((e) => e.podcast.title), ['Hoy']);
    final reason = state.forYou.single.reason as BecauseYouFollow;
    expect(reason.followed.title, 'Café');
    expect(reason.categories, ['History']);
  });

  test('a creator recommendation comes first; a GUID-only item is resolved '
      'by GUID, an unknown one is dropped, other media are skipped', () async {
    final cafe = followed('Café');
    subscriptions = [cafe];
    local.podroll[cafe.feedUrl] = [
      PodrollItem(
        feedUrl: Uri.parse('https://x.example.com/rss'),
        title: 'Directo',
      ),
      const PodrollItem(feedGuid: 'guid-1'),
      const PodrollItem(feedGuid: 'guid-unknown'),
      PodrollItem(
        feedUrl: Uri.parse('https://m.example.com/rss'),
        title: 'Música',
        medium: 'music',
      ),
    ];
    api.guids['guid-1'] = discoverPodcastOf('Resuelto', guid: 'guid-1');
    final state = await opened(container());
    expect(state.forYou.map((e) => e.podcast.title), ['Directo', 'Resuelto']);
    expect(state.forYou.map((e) => (e.reason as RecommendedBy).from.title), [
      'Café',
      'Café',
    ]);
    expect(api.guidCalls, ['guid-1', 'guid-unknown']);
  });

  test('a podroll item is resolved through the directory and shows its title, '
      'author and cover; one that cannot be resolved is not shown', () async {
    final cafe = followed('Café');
    subscriptions = [cafe];
    local.podroll[cafe.feedUrl] = [
      PodrollItem(
        feedGuid: 'g-news',
        feedUrl: Uri.parse('https://podnews.net/rss'),
      ),
      // Same GUID under another URL: one row.
      PodrollItem(
        feedGuid: 'g-news',
        feedUrl: Uri.parse('https://podnews.net/rss2'),
      ),
      // Not a podcast: the directory does not know it.
      PodrollItem(
        feedGuid: 'g-trailers',
        feedUrl: Uri.parse('https://podnews.net/sitemap/trailers.xml'),
      ),
      // The feed gave a title but the directory does not know the GUID.
      PodrollItem(
        feedGuid: 'g-lost',
        feedUrl: Uri.parse('https://lost.example.com/rss'),
        title: 'Lost',
      ),
      // No title anywhere.
      PodrollItem(feedUrl: Uri.parse('https://mp3s.nashownotes.com/pc20rss')),
      // The same feed as the first, spelled differently.
      PodrollItem(feedUrl: Uri.parse('HTTPS://podnews.net/rss'), title: 'Dup'),
      // A title from the feed and no GUID: kept.
      PodrollItem(
        feedUrl: Uri.parse('https://x.example.com/rss'),
        title: 'Directo',
      ),
    ];
    final image = Uri.parse('https://img.example.com/podnews.jpg');
    api.guids['g-news'] = DiscoverPodcast(
      feedUrl: Uri.parse('https://podnews.net/rss'),
      title: 'Podnews',
      author: 'James Cridland',
      imageUrl: image,
      podcastGuid: 'g-news',
    );
    final state = await opened(container());
    expect(state.forYou.map((e) => e.podcast.title), ['Podnews', 'Directo']);
    expect(state.forYou.first.podcast.author, 'James Cridland');
    expect(state.forYou.first.podcast.imageUrl, image);
  });

  test('Para ti does not depend on the chips: it is built from the top '
      'categories of the library in its main language', () async {
    final cafe = followed('Café');
    final risas = followed('Risas');
    final pelis = followed('Pelis');
    final gente = followed('Gente');
    final arte = followed('Arte');
    subscriptions = [cafe, risas, pelis, gente, arte];
    local.categories
      ..[cafe.feedUrl] = ['TV & Film', 'Comedy']
      ..[risas.feedUrl] = ['Comedy']
      ..[pelis.feedUrl] = ['TV & Film']
      ..[gente.feedUrl] = ['Society & Culture']
      ..[arte.feedUrl] = ['Arts'];
    api.categoryList = [
      const DiscoverCategory(10, 'TV'),
      const DiscoverCategory(11, 'Film'),
      comedy,
      const DiscoverCategory(13, 'Society'),
      const DiscoverCategory(14, 'Culture'),
      const DiscoverCategory(15, 'Arts'),
      const DiscoverCategory(99, 'Books'),
    ];
    api.trendingBy['es|12'] = [
      discoverPodcastOf('Chistes', categories: [comedy], score: 5),
    ];
    api.trendingBy['es|10'] = [
      discoverPodcastOf(
        'Series',
        categories: [const DiscoverCategory(10, 'TV')],
        score: 5,
      ),
    ];
    api.trendingBy['es|99'] = [
      discoverPodcastOf(
        'Libros',
        categories: [const DiscoverCategory(99, 'Books')],
      ),
    ];
    final c = container();
    final controller = c.read(discoverControllerProvider.notifier);
    await controller.open();
    await controller.selectCategory(99);
    final state = c.read(discoverControllerProvider);

    expect(state.forYou.map((e) => e.podcast.title).toSet(), {
      'Chistes',
      'Series',
    });
    final byTitle = {for (final e in state.forYou) e.podcast.title: e.reason};
    final why = byTitle['Chistes'] as BecauseYouFollow;
    expect(why.followed.title, anyOf('Café', 'Risas'));
    expect(why.categories, ['Comedy']);
    expect(why.language, 'es');
    // The three top categories (Comedy, TV & Film, Arts) and nothing else;
    // the chips (All, then Books) only feed Trending.
    final asked = api.trendingCalls.toSet();
    expect(asked, {'es|12', 'es|10', 'es|11', 'es|15', 'es|', 'es|99'});
    expect(state.trending!.value.single.title, 'Libros');
  });

  test('the trending behind Para ti is cached and served offline', () async {
    final cafe = followed('Café');
    subscriptions = [cafe];
    local.categories[cafe.feedUrl] = ['Comedy'];
    api.categoryList = [comedy];
    api.trendingBy['es|12'] = [
      discoverPodcastOf('Chistes', categories: [comedy]),
    ];
    await opened(container());

    now = now.add(const Duration(hours: 3));
    api.failure = const SearchException(SearchErrorKind.network, 'down');
    final state = await opened(container());
    expect(state.forYou.map((e) => e.podcast.title), ['Chistes']);
  });

  group('new shows', () {
    test('open asks for the new shows in the chosen language, else the '
        'languages of the library', () async {
      subscriptions = [followed('A', language: 'ca')];
      api.newShowsBy['ca,es'] = [discoverPodcastOf('Nou')];
      api.newShowsBy['ca'] = [discoverPodcastOf('Nova', language: 'ca')];
      final c = container();
      var state = await opened(c);
      expect(state.language, isNull);
      expect(api.newShowsCalls, ['ca,es']);
      expect(state.newShows!.value.map((p) => p.title), ['Nou']);

      await c.read(discoverControllerProvider.notifier).selectLanguage('ca');
      state = c.read(discoverControllerProvider);
      expect(api.newShowsCalls, ['ca,es', 'ca']);
      expect(state.newShows!.value.map((p) => p.title), ['Nova']);
    });

    test('a device language that is not known asks for any language', () async {
      device = '';
      api.newShowsBy[''] = [discoverPodcastOf('Any')];
      final state = await opened(container());
      expect(api.newShowsCalls, ['']);
      expect(state.newShows!.value.single.title, 'Any');
    });

    test('the cached copy shows at once and is not asked again within an '
        'hour; older it is refreshed', () async {
      api.newShowsBy['es'] = [discoverPodcastOf('Old')];
      await opened(container());
      expect(api.newShowsCalls, hasLength(1));

      now = now.add(const Duration(minutes: 30));
      api.newShowsBy['es'] = [discoverPodcastOf('New')];
      var state = await opened(container());
      expect(api.newShowsCalls, hasLength(1));
      expect(state.newShows!.value.single.title, 'Old');

      now = now.add(const Duration(minutes: 40));
      state = await opened(container());
      expect(api.newShowsCalls, hasLength(2));
      expect(state.newShows!.value.single.title, 'New');
    });

    test('offline: the copy stays and the failure is not an error of its '
        'own; retry asks again', () async {
      api.newShowsBy['es'] = [discoverPodcastOf('Old')];
      await opened(container());
      now = now.add(const Duration(hours: 3));
      api.failure = const SearchException(SearchErrorKind.network, 'down');
      final c = container();
      final state = await opened(c);
      expect(state.newShows!.value.single.title, 'Old');

      api.failure = null;
      api.newShowsBy['es'] = [discoverPodcastOf('Back')];
      await c.read(discoverControllerProvider.notifier).retry();
      expect(
        c.read(discoverControllerProvider).newShows!.value.single.title,
        'Back',
      );
    });
  });
}
