import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_discover.dart';

/// The device cache of Discover (D22 phase 4, T5): trending per language and
/// category for 24 h (refreshed on opening when older than 1 h), categories 7
/// days (never an empty list), podcasts by GUID 7 days. A failure never loses what is cached.
void main() {
  late FakeDiscoverApi api;
  late MemoryDiscoverCache cache;
  late DateTime now;
  late DiscoverRepository repository;

  setUp(() {
    api = FakeDiscoverApi();
    cache = MemoryDiscoverCache();
    now = DateTime.utc(2026, 12, 2, 10);
    repository = DiscoverRepository(api: api, cache: cache, now: () => now);
  });

  group('new shows', () {
    test('nothing cached reads as null', () async {
      expect(await repository.cachedNewShows(languages: ['es']), isNull);
    });

    test('a fetch is stored per language list, with its time; another '
        'language has its own entry', () async {
      api.newShowsBy['ca,es'] = [discoverPodcastOf('Nou')];
      final fetched = await repository.fetchNewShows(languages: ['es', 'ca']);
      expect(api.newShowsCalls, ['ca,es']);
      expect(fetched.fetchedAt, now);

      final cached = await repository.cachedNewShows(languages: ['ca', 'es']);
      expect(cached!.value.single.title, 'Nou');
      expect(cached.fetchedAt, now);
      expect(await repository.cachedNewShows(languages: ['es']), isNull);
    });

    test(
      'kept 24 h on the device, then gone; asked again after an hour',
      () async {
        api.newShowsBy['es'] = [discoverPodcastOf('Nou')];
        await repository.fetchNewShows(languages: ['es']);

        now = now.add(const Duration(hours: 1, minutes: 1));
        final cached = await repository.cachedNewShows(languages: ['es']);
        expect(cached, isNotNull);
        expect(repository.trendingNeedsRefresh(cached!), isTrue);

        now = now.add(const Duration(hours: 23));
        expect(await repository.cachedNewShows(languages: ['es']), isNull);
      },
    );

    test('a failed fetch throws and leaves the cached copy', () async {
      api.newShowsBy['es'] = [discoverPodcastOf('Nou')];
      await repository.fetchNewShows(languages: ['es']);
      api.failure = const SearchException(SearchErrorKind.network, 'down');
      await expectLater(
        repository.fetchNewShows(languages: ['es']),
        throwsA(isA<SearchException>()),
      );
      expect(
        (await repository.cachedNewShows(languages: ['es']))!
            .value
            .single
            .title,
        'Nou',
      );
    });
  });

  group('trending', () {
    test('nothing cached reads as null', () async {
      expect(await repository.cachedTrending(languages: ['es']), isNull);
    });

    test('a fetch is stored per language list and category, with its '
        'time', () async {
      api.trendingBy['es|62'] = [discoverPodcastOf('Hoy', score: 5)];
      final fetched = await repository.fetchTrending(
        languages: ['es'],
        category: 62,
      );
      expect(fetched.value.single.title, 'Hoy');
      expect(fetched.fetchedAt, now);

      final cached = await repository.cachedTrending(
        languages: ['es'],
        category: 62,
      );
      expect(cached!.value.single.title, 'Hoy');
      expect(cached.value.single.feedUrl, fetched.value.single.feedUrl);
      expect(cached.value.single.trendScore, 5);
      expect(cached.fetchedAt, now);
      // Another category or language has its own entry.
      expect(await repository.cachedTrending(languages: ['es']), isNull);
      expect(
        await repository.cachedTrending(languages: ['ca'], category: 62),
        isNull,
      );
    });

    test('the order of the languages does not matter', () async {
      api.trendingBy['ca,es|'] = [discoverPodcastOf('Hoy')];
      await repository.fetchTrending(languages: ['es', 'ca']);
      expect(api.trendingCalls, ['ca,es|']);
      expect(
        await repository.cachedTrending(languages: ['ca', 'es']),
        isNotNull,
      );
    });

    test('older than 24 h is not served; just under is', () async {
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      await repository.fetchTrending(languages: ['es']);
      now = now.add(const Duration(hours: 23, minutes: 59));
      expect(await repository.cachedTrending(languages: ['es']), isNotNull);
      now = now.add(const Duration(minutes: 2));
      expect(await repository.cachedTrending(languages: ['es']), isNull);
    });

    test('is stale for a refresh when older than 1 h', () async {
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      final fetched = await repository.fetchTrending(languages: ['es']);
      expect(repository.trendingNeedsRefresh(fetched), isFalse);
      now = now.add(const Duration(hours: 1));
      expect(repository.trendingNeedsRefresh(fetched), isFalse);
      now = now.add(const Duration(minutes: 1));
      expect(repository.trendingNeedsRefresh(fetched), isTrue);
    });

    test('a failed fetch throws and keeps the cached copy', () async {
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      await repository.fetchTrending(languages: ['es']);
      api.failure = const SearchException(SearchErrorKind.network, 'x');
      now = now.add(const Duration(hours: 2));
      await expectLater(
        repository.fetchTrending(languages: ['es']),
        throwsA(isA<SearchException>()),
      );
      final cached = await repository.cachedTrending(languages: ['es']);
      expect(cached!.value.single.title, 'Hoy');
      expect(cached.fetchedAt, DateTime.utc(2026, 12, 2, 10));
    });

    test(
      'an empty answer is returned but not stored as a fresh entry',
      () async {
        api.trendingBy['es|'] = [];
        final fetched = await repository.fetchTrending(languages: ['es']);
        expect(fetched.value, isEmpty);
        expect(await repository.cachedTrending(languages: ['es']), isNull);
      },
    );

    test(
      'an empty answer keeps the last non-empty copy and its time',
      () async {
        api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
        await repository.fetchTrending(languages: ['es']);
        final firstAt = now;
        now = now.add(const Duration(hours: 2));
        api.trendingBy['es|'] = [];
        final fetched = await repository.fetchTrending(languages: ['es']);
        expect(fetched.value.single.title, 'Hoy');
        expect(fetched.fetchedAt, firstAt);
        expect(repository.trendingNeedsRefresh(fetched), isTrue);
        final cached = await repository.cachedTrending(languages: ['es']);
        expect(cached!.value.single.title, 'Hoy');
        expect(cached.fetchedAt, firstAt);
      },
    );

    test(
      'an empty entry stored fresh by the old build reads as absent',
      () async {
        cache.values['trending|es|'] =
            '{"at":"${now.toIso8601String()}","data":[]}';
        expect(await repository.cachedTrending(languages: ['es']), isNull);
      },
    );

    test('an unreadable cached entry reads as nothing', () async {
      cache.values.updateAll((k, v) => 'not json');
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      await repository.fetchTrending(languages: ['es']);
      cache.values.updateAll((k, v) => '{"at":"x"}');
      expect(await repository.cachedTrending(languages: ['es']), isNull);
    });
  });

  group('home suggestions', () {
    test('nothing cached reads as null', () async {
      expect(await repository.cachedHomeSuggestions(language: 'es'), isNull);
    });

    test('a fetch is stored under its own key, apart from trending', () async {
      api.homeBy['es'] = [discoverPodcastOf('Curado')];
      api.trendingBy['es|'] = [discoverPodcastOf('Hoy')];
      final fetched = await repository.fetchHomeSuggestions(language: 'es');
      expect(api.homeCalls, ['es']);
      expect(api.trendingCalls, isEmpty);
      expect(fetched.fetchedAt, now);

      final cached = await repository.cachedHomeSuggestions(language: 'es');
      expect(cached!.value.single.title, 'Curado');
      expect(cached.fetchedAt, now);
      expect(cache.values.keys, ['home|es']);
      // Trending and other languages do not see it, and the other way round.
      expect(await repository.cachedTrending(languages: ['es']), isNull);
      expect(await repository.cachedHomeSuggestions(language: 'ca'), isNull);
      await repository.fetchTrending(languages: ['es']);
      expect(
        (await repository.cachedHomeSuggestions(language: 'es'))!
            .value
            .single
            .title,
        'Curado',
      );
    });

    test('no language asks for any and has its own entry', () async {
      api.homeBy[''] = [discoverPodcastOf('Curado', language: null)];
      await repository.fetchHomeSuggestions();
      expect(api.homeCalls, ['']);
      expect(await repository.cachedHomeSuggestions(), isNotNull);
      expect(cache.values.keys, ['home|']);
    });

    test('older than 24 h is not served; just under is', () async {
      api.homeBy['es'] = [discoverPodcastOf('Curado')];
      await repository.fetchHomeSuggestions(language: 'es');
      now = now.add(const Duration(hours: 23, minutes: 59));
      expect(await repository.cachedHomeSuggestions(language: 'es'), isNotNull);
      now = now.add(const Duration(minutes: 2));
      expect(await repository.cachedHomeSuggestions(language: 'es'), isNull);
    });

    test('is stale for a refresh when older than 1 h', () async {
      api.homeBy['es'] = [discoverPodcastOf('Curado')];
      final fetched = await repository.fetchHomeSuggestions(language: 'es');
      now = now.add(const Duration(hours: 1));
      expect(repository.trendingNeedsRefresh(fetched), isFalse);
      now = now.add(const Duration(minutes: 1));
      expect(repository.trendingNeedsRefresh(fetched), isTrue);
    });

    test('a failed fetch throws and keeps the cached copy', () async {
      api.homeBy['es'] = [discoverPodcastOf('Curado')];
      await repository.fetchHomeSuggestions(language: 'es');
      api.failure = const SearchException(SearchErrorKind.network, 'x');
      await expectLater(
        repository.fetchHomeSuggestions(language: 'es'),
        throwsA(isA<SearchException>()),
      );
      expect(
        (await repository.cachedHomeSuggestions(language: 'es'))!
            .value
            .single
            .title,
        'Curado',
      );
    });
  });

  group('categories', () {
    test('cached for 7 days', () async {
      api.categoryList = [history, science];
      expect(await repository.cachedCategories(), isNull);
      await repository.fetchCategories();
      now = now.add(const Duration(days: 6, hours: 23));
      final cached = await repository.cachedCategories();
      expect([for (final c in cached!.value) c.name], ['History', 'Science']);
      expect(cached.value.first.id, 62);
      now = now.add(const Duration(hours: 2));
      expect(await repository.cachedCategories(), isNull);
    });

    test('an empty answer is returned but not stored', () async {
      api.categoryList = [];
      expect((await repository.fetchCategories()).value, isEmpty);
      expect(cache.values, isEmpty);
      expect(await repository.cachedCategories(), isNull);
    });

    test('an empty list stored by builds 20/21 reads as missing', () async {
      cache.values['categories'] =
          '{"at":"${now.toIso8601String()}","data":[]}';
      expect(await repository.cachedCategories(), isNull);
    });
  });

  group('podcast by GUID', () {
    test('is fetched once and served from the cache for 7 days', () async {
      api.guids['g1'] = discoverPodcastOf('Terra', guid: 'g1');
      expect((await repository.podcastByGuid('g1'))!.title, 'Terra');
      now = now.add(const Duration(days: 6));
      expect((await repository.podcastByGuid('g1'))!.title, 'Terra');
      expect(api.guidCalls, ['g1']);
      now = now.add(const Duration(days: 2));
      await repository.podcastByGuid('g1');
      expect(api.guidCalls, ['g1', 'g1']);
    });

    test('an unknown GUID is null and not cached', () async {
      expect(await repository.podcastByGuid('nope'), isNull);
      await repository.podcastByGuid('nope');
      expect(api.guidCalls, ['nope', 'nope']);
    });

    test('a failure is null and a stale copy is still used', () async {
      api.guids['g1'] = discoverPodcastOf('Terra', guid: 'g1');
      await repository.podcastByGuid('g1');
      api.failure = const SearchException(SearchErrorKind.network, 'x');
      now = now.add(const Duration(days: 9));
      expect((await repository.podcastByGuid('g1'))!.title, 'Terra');
      expect(await repository.podcastByGuid('other'), isNull);
    });

    test('concurrent asks for one GUID make one call', () async {
      api.guids['g1'] = discoverPodcastOf('Terra', guid: 'g1');
      final results = await Future.wait([
        repository.podcastByGuid('g1'),
        repository.podcastByGuid('g1'),
      ]);
      expect(results.map((p) => p?.title), ['Terra', 'Terra']);
      expect(api.guidCalls, ['g1']);
    });
  });

  test('podcasts of a person are asked every time, not cached', () async {
    api.people['Ana'] = [discoverPodcastOf('Hoy')];
    expect((await repository.podcastsOfPerson('Ana')).single.title, 'Hoy');
    await repository.podcastsOfPerson('Ana');
    expect(api.personCalls, ['Ana', 'Ana']);
    expect(cache.values, isEmpty);
  });
}
