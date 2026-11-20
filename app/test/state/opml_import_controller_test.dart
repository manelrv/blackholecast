import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/opml_feed.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/state/opml_import_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Repository whose subscribe calls wait until the test releases them.
class ScriptedRepository implements PodcastRepository {
  @override
  Future<void> cleanUpRemoteUnsubscribe(Uri feedUrl, int revision) async {}

  ScriptedRepository({this.gated = false});

  final bool gated;
  final calls = <Uri>[];
  final stored = <Uri>{};
  final failures = <Uri, Object>{};
  final _gates = <Uri, Completer<void>>{};
  int active = 0;
  int maxActive = 0;

  Completer<void> _gate(Uri url) => _gates.putIfAbsent(url, Completer.new);

  void release(String url) => _gate(Uri.parse(url)).complete();

  @override
  Future<Podcast> subscribe(Uri feedUrl, {FeedCredentials? credentials}) async {
    calls.add(feedUrl);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      if (gated) await _gate(feedUrl).future;
      final failure = failures[feedUrl];
      if (failure != null) throw failure;
      stored.add(feedUrl);
      return Podcast(feedUrl: feedUrl, title: 'stored');
    } finally {
      active--;
    }
  }

  @override
  Stream<List<Podcast>> watchSubscriptions() => const Stream.empty();

  @override
  Future<void> unsubscribe(Uri feedUrl) async {}

  @override
  Future<List<Episode>> refresh(
    Uri feedUrl, {
    FeedCredentials? credentials,
  }) async => const [];

  @override
  Future<RefreshSummary> refreshAll() async =>
      const RefreshSummary(newEpisodes: [], failed: 0);

  @override
  Stream<RefreshProblem?> watchRefreshProblem(Uri feedUrl) =>
      const Stream.empty();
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
}
