import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/opml_feed.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/state/cover_preloader.dart';
import 'package:blackholecast/state/opml_import_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_cover_cache_manager.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/pump_app.dart' show episodeOf;

/// Repository whose subscribe calls wait until the test releases them.
class ScriptedRepository implements PodcastRepository {
  @override
  Future<void> cleanUpRemoteUnsubscribe(Uri feedUrl, int revision) async {}

  ScriptedRepository({this.gated = false});

  final bool gated;
  final calls = <Uri>[];
  final stored = <Uri>{};
  final failures = <Uri, Object>{};
  final episodes = <Uri, List<Episode>>{};
  final covers = <Uri, Uri>{};
  final _gates = <Uri, Completer<void>>{};
  int active = 0;
  int maxActive = 0;

  Completer<void> _gate(Uri url) => _gates.putIfAbsent(url, Completer.new);

  void release(String url) => _gate(Uri.parse(url)).complete();

  @override
  Future<Podcast> subscribe(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedUpdated? previewFeed,
  }) async {
    calls.add(feedUrl);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      if (gated) await _gate(feedUrl).future;
      final failure = failures[feedUrl];
      if (failure != null) throw failure;
      stored.add(feedUrl);
      return Podcast(
        feedUrl: feedUrl,
        title: 'stored',
        imageUrl: covers[feedUrl],
        episodes: episodes[feedUrl] ?? const [],
      );
    } finally {
      active--;
    }
  }

  @override
  Stream<List<Podcast>> watchSubscriptions() => const Stream.empty();

  @override
  Stream<List<Podcast>> watchHomePodcasts() => const Stream.empty();

  @override
  Future<void> unsubscribe(Uri feedUrl) async {}

  @override
  Future<List<Episode>> refresh(
    Uri feedUrl, {
    FeedCredentials? credentials,
  }) async => const [];

  @override
  Future<void> loadMoreEpisodes(Uri feedUrl) async {}

  @override
  Future<RefreshSummary> refreshAll({
    void Function(RefreshProgress progress)? onProgress,
  }) async => const RefreshSummary(newEpisodes: [], failed: 0);

  @override
  Stream<RefreshProblem?> watchRefreshProblem(Uri feedUrl) =>
      const Stream.empty();

  @override
  Stream<Set<Uri>> watchLoginUnreadableFeeds() => const Stream.empty();
}

OpmlFeed feed(int n) => OpmlFeed(
  feedUrl: Uri.parse('https://show$n.example.com/feed'),
  title: 'Show $n',
);

Uri url(int n) => feed(n).feedUrl;

FeedFetchException fetchError(FeedFetchErrorKind kind) =>
    FeedFetchException(kind, 'x');

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('feed resolver (iVoox mirrors, S6)', () {
    final ivoox = Uri.parse('https://feeds.ivoox.com/feed_fg_f19_filtro_1.xml');
    final external = Uri.parse('https://example.com/19.rss');

    test('a resolved outline is subscribed at the resolved URL', () async {
      final repository = ScriptedRepository();
      final controller = OpmlImportController(
        repository: repository,
        feeds: [
          OpmlFeed(feedUrl: ivoox, title: 'iVoox show'),
          feed(1),
        ],
        subscribed: const {},
        resolveFeed: (u) async => u == ivoox ? external : u,
      );
      await controller.start();
      expect(repository.calls, [external, url(1)]);
      expect(controller.added, hasLength(2));
    });

    test('without a resolver the outline URL is used as is', () async {
      final repository = ScriptedRepository();
      final controller = OpmlImportController(
        repository: repository,
        feeds: [OpmlFeed(feedUrl: ivoox, title: 'iVoox show')],
        subscribed: const {},
      );
      await controller.start();
      expect(repository.calls, [ivoox]);
    });

    test('an already followed outline is not resolved or imported', () async {
      final repository = ScriptedRepository();
      var resolved = 0;
      final controller = OpmlImportController(
        repository: repository,
        feeds: [OpmlFeed(feedUrl: ivoox, title: 'iVoox show')],
        subscribed: {normalizeFeedUrl(ivoox)},
        resolveFeed: (u) async {
          resolved++;
          return external;
        },
      );
      await controller.start();
      expect(resolved, 0);
      expect(repository.calls, isEmpty);
    });
  });

  group('cover preload', () {
    late FakeCoverCacheManager cache;
    late ScriptedRepository repository;

    setUp(() {
      cache = FakeCoverCacheManager();
      repository = ScriptedRepository();
      for (var i = 1; i <= 3; i++) {
        repository.covers[url(i)] = Uri.parse('https://img.example.com/$i.jpg');
      }
    });

    OpmlImportController controllerOf(
      List<OpmlFeed> feeds, {
      ScriptedRepository? repo,
    }) => OpmlImportController(
      repository: repo ?? repository,
      feeds: feeds,
      subscribed: const {},
      coverPreloader: CoverPreloader(cache),
    );

    test('after an import the covers of the added podcasts load', () async {
      repository.failures[url(2)] = fetchError(FeedFetchErrorKind.network);
      final controller = controllerOf([feed(1), feed(2), feed(3)]);
      await controller.start();
      await settle();
      expect(cache.fetched.toSet(), {
        'https://img.example.com/1.jpg',
        'https://img.example.com/3.jpg',
      });
      expect(controller.phase, OpmlImportPhase.done);
    });

    test('the import finishes without waiting for the covers', () async {
      cache.fetchGate = Completer<void>().future;
      final controller = controllerOf([feed(1)]);
      await controller.start().timeout(const Duration(seconds: 1));
      expect(controller.phase, OpmlImportPhase.done);
    });

    test('a cancel before any podcast is added preloads nothing', () async {
      final gated = ScriptedRepository(gated: true)
        ..covers.addAll(repository.covers);
      final controller = controllerOf([feed(1), feed(2)], repo: gated);
      final done = controller.start();
      await settle();
      controller.cancel();
      // Nothing was stored: the ones in flight fail.
      gated.failures[url(1)] = fetchError(FeedFetchErrorKind.network);
      gated.failures[url(2)] = fetchError(FeedFetchErrorKind.network);
      gated.release('https://show1.example.com/feed');
      gated.release('https://show2.example.com/feed');
      await done;
      await settle();
      expect(controller.added, isEmpty);
      expect(cache.fetched, isEmpty);
    });

    test('a cancel after some were added preloads those', () async {
      final gated = ScriptedRepository(gated: true)
        ..covers.addAll(repository.covers);
      final controller = OpmlImportController(
        repository: gated,
        feeds: [feed(1), feed(2), feed(3)],
        subscribed: const {},
        concurrency: 1,
        coverPreloader: CoverPreloader(cache),
      );
      final done = controller.start();
      await settle();
      gated.release('https://show1.example.com/feed');
      await settle();
      // Podcast 2 is in flight: it still finishes; 3 is never started.
      controller.cancel();
      gated.release('https://show2.example.com/feed');
      await done;
      await settle();
      expect(gated.calls, [url(1), url(2)]);
      expect(cache.fetched, [
        'https://img.example.com/1.jpg',
        'https://img.example.com/2.jpg',
      ]);
    });
  });

  group('preview', () {
    test('marks subscribed podcasts and leaves them unselected', () {
      final controller = OpmlImportController(
        repository: ScriptedRepository(),
        feeds: [feed(1), feed(2), feed(3)],
        subscribed: {normalizeFeedUrl(url(2))},
      );
      expect(controller.phase, OpmlImportPhase.preview);
      expect(controller.entries.map((e) => e.alreadySubscribed), [
        false,
        true,
        false,
      ]);
      expect(controller.entries.map((e) => e.selected), [true, false, true]);
      expect(controller.selectedCount, 2);
    });

    test('select none / all, never selecting subscribed ones', () {
      final controller = OpmlImportController(
        repository: ScriptedRepository(),
        feeds: [feed(1), feed(2), feed(3)],
        subscribed: {normalizeFeedUrl(url(2))},
      );
      controller.selectNone();
      expect(controller.selectedCount, 0);
      controller.selectAll();
      expect(controller.selectedCount, 2);
      controller.setSelected(1, true);
      expect(controller.entries[1].selected, isFalse);
      controller.setSelected(0, false);
      expect(controller.selectedCount, 1);
    });

    test('the subscribed check ignores case, default port and fragment', () {
      final controller = OpmlImportController(
        repository: ScriptedRepository(),
        feeds: [
          OpmlFeed(
            feedUrl: Uri.parse('https://Show1.Example.com:443/feed#x'),
            title: 'Show 1',
          ),
        ],
        subscribed: {normalizeFeedUrl(url(1))},
      );
      expect(controller.entries.single.alreadySubscribed, isTrue);
    });

    test('notifies listeners when the selection changes', () {
      final controller = OpmlImportController(
        repository: ScriptedRepository(),
        feeds: [feed(1)],
        subscribed: const {},
      );
      var notified = 0;
      controller.addListener(() => notified++);
      controller.setSelected(0, false);
      expect(notified, 1);
    });
  });

  group('import', () {
    test('subscribes only the selected podcasts and summarizes', () async {
      final repository = ScriptedRepository();
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1), feed(2), feed(3), feed(4)],
        subscribed: {normalizeFeedUrl(url(2))},
      );
      controller.setSelected(3, false);
      await controller.start();

      expect(repository.calls, [url(1), url(3)]);
      expect(controller.phase, OpmlImportPhase.done);
      expect(controller.added.map((e) => e.feed.title), ['Show 1', 'Show 3']);
      expect(controller.alreadySubscribed.map((e) => e.feed.title), ['Show 2']);
      expect(controller.failed, isEmpty);
      expect(controller.total, 2);
      expect(controller.finished, 2);
    });

    test('runs at most 4 subscribes at once by default', () async {
      final repository = ScriptedRepository(gated: true);
      final controller = OpmlImportController(
        repository: repository,
        feeds: [for (var i = 1; i <= 10; i++) feed(i)],
        subscribed: const {},
      );
      final done = controller.start();
      await settle();
      expect(repository.calls, hasLength(4));
      expect(controller.phase, OpmlImportPhase.importing);

      for (var i = 1; i <= 10; i++) {
        repository.release('https://show$i.example.com/feed');
        await settle();
      }
      await done;
      expect(repository.maxActive, 4);
      expect(repository.calls, hasLength(10));
      expect(controller.added, hasLength(10));
    });

    test('the concurrency is injectable', () async {
      final repository = ScriptedRepository(gated: true);
      final controller = OpmlImportController(
        repository: repository,
        feeds: [for (var i = 1; i <= 5; i++) feed(i)],
        subscribed: const {},
        concurrency: 2,
      );
      final done = controller.start();
      await settle();
      expect(repository.calls, hasLength(2));
      for (var i = 1; i <= 5; i++) {
        repository.release('https://show$i.example.com/feed');
        await settle();
      }
      await done;
      expect(repository.maxActive, 2);
    });

    test('reports progress as finished of total', () async {
      final repository = ScriptedRepository(gated: true);
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1), feed(2), feed(3)],
        subscribed: const {},
        concurrency: 1,
      );
      final seen = <int>[];
      controller.addListener(() => seen.add(controller.finished));
      final done = controller.start();
      await settle();
      expect(controller.total, 3);
      expect(controller.finished, 0);
      repository.release('https://show1.example.com/feed');
      await settle();
      expect(controller.finished, 1);
      repository.release('https://show2.example.com/feed');
      repository.release('https://show3.example.com/feed');
      await done;
      expect(controller.finished, 3);
      expect(seen, containsAllInOrder([0, 1, 2, 3]));
    });

    test('cancel stops starting new subscribes, keeps imported ones', () async {
      final repository = ScriptedRepository(gated: true);
      final controller = OpmlImportController(
        repository: repository,
        feeds: [for (var i = 1; i <= 6; i++) feed(i)],
        subscribed: const {},
        concurrency: 2,
      );
      final done = controller.start();
      await settle();
      controller.cancel();
      repository.release('https://show1.example.com/feed');
      repository.release('https://show2.example.com/feed');
      await done;

      expect(repository.calls, hasLength(2));
      expect(repository.stored, {url(1), url(2)});
      expect(controller.phase, OpmlImportPhase.done);
      expect(controller.cancelled, isTrue);
      expect(controller.added, hasLength(2));
      expect(controller.notImported, hasLength(4));
    });

    test('collects failures with the reason of the fetch error', () async {
      final repository = ScriptedRepository()
        ..failures[url(2)] = fetchError(FeedFetchErrorKind.notFound)
        ..failures[url(3)] = fetchError(FeedFetchErrorKind.timeout)
        ..failures[url(4)] = StateError('boom');
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1), feed(2), feed(3), feed(4)],
        subscribed: const {},
      );
      await controller.start();
      expect(controller.added, hasLength(1));
      expect(controller.failed.map((e) => (e.feed.title, e.errorKind)), [
        ('Show 2', FeedFetchErrorKind.notFound),
        ('Show 3', FeedFetchErrorKind.timeout),
        ('Show 4', FeedFetchErrorKind.network),
      ]);
      expect(controller.finished, 4);
    });

    test('retry runs only the failed ones again', () async {
      final repository = ScriptedRepository()
        ..failures[url(2)] = fetchError(FeedFetchErrorKind.network)
        ..failures[url(3)] = fetchError(FeedFetchErrorKind.network);
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1), feed(2), feed(3)],
        subscribed: const {},
      );
      await controller.start();
      repository.calls.clear();
      repository.failures.remove(url(2));

      await controller.retryFailed();

      expect(repository.calls, [url(2), url(3)]);
      expect(controller.added.map((e) => e.feed.title), ['Show 1', 'Show 2']);
      expect(controller.failed.map((e) => e.feed.title), ['Show 3']);
      expect(controller.phase, OpmlImportPhase.done);
    });

    test('retry runs only the failures a retry can fix (S2)', () async {
      final repository = ScriptedRepository()
        ..failures[url(1)] = fetchError(FeedFetchErrorKind.notFound)
        ..failures[url(2)] = fetchError(FeedFetchErrorKind.network)
        ..failures[url(3)] = fetchError(FeedFetchErrorKind.tooLarge)
        ..failures[url(4)] = const FeedFetchException(
          FeedFetchErrorKind.httpStatus,
          'x',
          statusCode: 503,
        );
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1), feed(2), feed(3), feed(4)],
        subscribed: const {},
      );
      await controller.start();
      expect(controller.retryable.map((e) => e.feed.title), [
        'Show 2',
        'Show 4',
      ]);
      repository.calls.clear();

      await controller.retryFailed();

      expect(repository.calls, [url(2), url(4)]);
    });

    test('which failures are retryable (S2)', () {
      const ok = {FeedFetchErrorKind.network, FeedFetchErrorKind.timeout};
      for (final kind in FeedFetchErrorKind.values) {
        if (kind == FeedFetchErrorKind.httpStatus) continue;
        expect(fetchError(kind).retryable, ok.contains(kind), reason: '$kind');
      }
      bool http(int status) => FeedFetchException(
        FeedFetchErrorKind.httpStatus,
        'x',
        statusCode: status,
      ).retryable;
      expect([http(500), http(503), http(429), http(408)], everyElement(true));
      expect([http(418), http(302)], everyElement(false));
    });

    test('start does nothing when nothing is selected', () async {
      final repository = ScriptedRepository();
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1)],
        subscribed: const {},
      )..selectNone();
      await controller.start();
      expect(repository.calls, isEmpty);
      expect(controller.phase, OpmlImportPhase.preview);
    });

    test('disposing mid-import keeps what was imported and stops', () async {
      final repository = ScriptedRepository(gated: true);
      final controller = OpmlImportController(
        repository: repository,
        feeds: [for (var i = 1; i <= 4; i++) feed(i)],
        subscribed: const {},
        concurrency: 1,
      );
      final done = controller.start();
      await settle();
      repository.release('https://show1.example.com/feed');
      await settle();
      controller.dispose();
      repository.release('https://show2.example.com/feed');
      await done;
      expect(repository.stored, {url(1), url(2)});
      expect(repository.calls, hasLength(2));
    });
  });

  group('start point (S3)', () {
    final cutoff = DateTime.utc(2026, 12, 7, 12);
    Episode ep(String guid, DateTime? at) => episodeOf(guid, publishedAt: at);

    (ScriptedRepository, FakeEpisodeStateRepository, OpmlImportController)
    build({Set<Uri> subscribed = const {}}) {
      final repository = ScriptedRepository();
      final states = FakeEpisodeStateRepository();
      final controller = OpmlImportController(
        repository: repository,
        feeds: [feed(1), feed(2)],
        subscribed: subscribed,
        states: states,
        clock: () => cutoff,
      );
      return (repository, states, controller);
    }

    test('everything unplayed (the default) writes no episode state', () async {
      final (repository, states, controller) = build();
      repository.episodes[url(1)] = [ep('old', DateTime.utc(2020))];

      await controller.start();

      expect(states.markPlayedCalls, isEmpty);
      expect(await states.get(url(1), 'old'), const EpisodeState());
    });

    test('only new marks what was published up to the cutoff', () async {
      final (repository, states, controller) = build();
      repository.episodes[url(1)] = [
        ep('old', DateTime.utc(2020)),
        ep('exact', cutoff),
        ep('later', cutoff.add(const Duration(seconds: 1))),
        ep('undated', null),
      ];

      await controller.start(startPoint: OpmlStartPoint.onlyNew);

      expect((await states.get(url(1), 'old')).played, isTrue);
      expect((await states.get(url(1), 'exact')).played, isTrue);
      expect((await states.get(url(1), 'undated')).played, isTrue);
      expect((await states.get(url(1), 'later')).played, isFalse);
    });

    test('only new leaves podcasts that were already followed alone', () async {
      final (repository, states, controller) = build(
        subscribed: {normalizeFeedUrl(url(2))},
      );
      repository.episodes[url(1)] = [ep('a', DateTime.utc(2020))];
      repository.episodes[url(2)] = [ep('b', DateTime.utc(2020))];

      await controller.start(startPoint: OpmlStartPoint.onlyNew);

      expect(repository.calls, [url(1)]);
      expect(states.markPlayedCalls.map((c) => c.$1), everyElement(url(1)));
      expect((await states.get(url(2), 'b')).played, isFalse);
    });

    test('only new never overwrites state a re-followed podcast has', () async {
      final (repository, states, controller) = build();
      repository.episodes[url(1)] = [
        ep('started', DateTime.utc(2020)),
        ep('played', DateTime.utc(2020, 2)),
        ep('untouched', DateTime.utc(2020, 3)),
      ];
      const started = EpisodeState(position: Duration(minutes: 7));
      final played = EpisodeState(
        played: true,
        playedAt: DateTime.utc(2025, 5, 5),
      );
      states.seed(url(1), 'started', started);
      states.seed(url(1), 'played', played);

      await controller.start(startPoint: OpmlStartPoint.onlyNew);

      expect(await states.get(url(1), 'started'), started);
      expect(await states.get(url(1), 'played'), played);
      expect((await states.get(url(1), 'untouched')).played, isTrue);
    });

    test('only new marks nothing for a podcast that failed', () async {
      final (repository, states, controller) = build();
      repository.episodes[url(1)] = [ep('a', DateTime.utc(2020))];
      repository.failures[url(1)] = fetchError(FeedFetchErrorKind.network);

      await controller.start(startPoint: OpmlStartPoint.onlyNew);

      expect(states.markPlayedCalls, isEmpty);
    });

    test('a retry keeps the choice and the original cutoff', () async {
      final (repository, states, controller) = build();
      repository.episodes[url(1)] = [
        ep('old', DateTime.utc(2020)),
        ep('later', cutoff.add(const Duration(days: 1))),
      ];
      repository.failures[url(1)] = fetchError(FeedFetchErrorKind.network);
      await controller.start(startPoint: OpmlStartPoint.onlyNew);

      repository.failures.remove(url(1));
      await controller.retryFailed();

      expect((await states.get(url(1), 'old')).played, isTrue);
      expect((await states.get(url(1), 'later')).played, isFalse);
    });
  });
}
