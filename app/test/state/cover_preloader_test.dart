import 'dart:async';

import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/cover_preloader.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_auto_downloader.dart';
import '../support/fake_cover_cache_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_refresh_stamp_store.dart';
import '../support/fake_sync_controller.dart';
import '../support/pump_app.dart' show podcastOf, episodeOf;

Uri cover(String name) => Uri.parse('https://img.example.com/$name.jpg');

void main() {
  late FakeCoverCacheManager cache;

  setUp(() => cache = FakeCoverCacheManager());

  group('CoverPreloader', () {
    test('fetches only the covers that are not cached yet', () async {
      cache.cached.add(cover('a').toString());
      await CoverPreloader(cache).preload([cover('a'), cover('b'), cover('c')]);
      expect(cache.fetched, [cover('b').toString(), cover('c').toString()]);
    });

    test('skips missing covers and non-http addresses, and repeats', () async {
      await CoverPreloader(
        cache,
      ).preload([null, Uri.parse('file:///etc/hosts'), cover('a'), cover('a')]);
      expect(cache.fetched, [cover('a').toString()]);
    });

    test('runs at most 4 at a time and still fetches all', () async {
      final gate = Completer<void>();
      cache.fetchGate = gate.future;
      final done = CoverPreloader(cache)
          .preload([for (var i = 0; i < 10; i++) cover('$i')]);
      await Future<void>.delayed(Duration.zero);
      expect(cache.fetched, hasLength(4));
      gate.complete();
      await done;
      expect(cache.fetched, hasLength(10));
      expect(cache.maxConcurrentFetches, 4);
    });

    test('a second preload while one runs starts no more downloads', () async {
      // Two refreshes in a row must not double the four-at-a-time limit.
      final gate = Completer<void>();
      cache.fetchGate = gate.future;
      final preloader = CoverPreloader(cache);
      final first = preloader.preload([
        for (var i = 0; i < 6; i++) cover('$i'),
      ]);
      await Future<void>.delayed(Duration.zero);
      final second = preloader.preload([
        for (var i = 0; i < 6; i++) cover('x$i'),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(cache.maxConcurrentFetches, 4);
      gate.complete();
      await Future.wait([first, second]);
      expect(cache.maxConcurrentFetches, 4);
      expect(cache.fetched.where((u) => u.contains('/x')), isEmpty);
    });

    test('a failing cover is ignored and the others still load', () async {
      cache.failing.add(cover('a').toString());
      await CoverPreloader(cache).preload([cover('a'), cover('b')]);
      expect(cache.fetched, hasLength(2));
      expect(cache.cached, {cover('b').toString()});
    });
  });

  group('after a feed refresh', () {
    late FakePodcastRepository repository;
    late ProviderContainer container;

    void build(List<Podcast> podcasts) {
      repository = FakePodcastRepository(podcasts);
      container = ProviderContainer(
        overrides: [
          refreshStampStoreProvider.overrideWithValue(FakeRefreshStampStore()),
          podcastRepositoryProvider.overrideWithValue(repository),
          coverCacheManagerProvider.overrideWithValue(cache),
          syncControllerProvider.overrideWithValue(FakeSyncController()),
          autoDownloaderProvider.overrideWithValue(FakeAutoDownloader()),
        ],
      );
      addTearDown(container.dispose);
    }

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('requests only the missing podcast covers, never episodes', () async {
      build([
        podcastOf(
          'Alpha',
          imageUrl: cover('alpha'),
          episodes: [episodeOf('e1')],
        ),
        podcastOf('Bravo', imageUrl: cover('bravo')),
        podcastOf('Charlie'),
      ]);
      cache.cached.add(cover('alpha').toString());
      await container.read(feedRefreshControllerProvider).refreshAll();
      await settle();
      expect(cache.fetched, [cover('bravo').toString()]);
    });

    test('a failing preload never fails the refresh', () async {
      build([podcastOf('Alpha', imageUrl: cover('alpha'))]);
      cache.failing.add(cover('alpha').toString());
      final summary = await container
          .read(feedRefreshControllerProvider)
          .refreshAll();
      await settle();
      expect(summary.failed, 0);
      expect(cache.fetched, [cover('alpha').toString()]);
    });

    test('the refresh result does not wait for the preload', () async {
      build([podcastOf('Alpha', imageUrl: cover('alpha'))]);
      cache.fetchGate = Completer<void>().future;
      final summary = await container
          .read(feedRefreshControllerProvider)
          .refreshAll();
      expect(summary.failed, 0);
    });
  });
}
