import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_refresh_stamp_store.dart';

void main() {
  late FakePodcastRepository repository;
  late DateTime now;
  late FeedRefreshController controller;

  setUp(() {
    repository = FakePodcastRepository();
    now = DateTime.utc(2026, 3, 1, 12);
    controller = FeedRefreshController(repository, clock: () => now);
  });

  test('refreshAll returns the repository summary', () async {
    repository.refreshAllResult = const RefreshSummary(
      newEpisodes: [],
      failed: 2,
    );
    final summary = await controller.refreshAll();
    expect(summary.failed, 2);
    expect(repository.refreshAllCalls, 1);
  });

  test('a running refresh is shared, not started twice', () async {
    final gate = Completer<void>();
    repository.refreshGate = gate.future;
    final first = controller.refreshAll();
    final second = controller.refreshAll();
    final third = controller.refreshAll(onlyIfStale: true);
    expect(identical(first, second), isTrue);
    expect(identical(first, third), isTrue);
    gate.complete();
    await first;
    expect(repository.refreshAllCalls, 1);
  });

  test('progress follows the repository run and clears when it ends', () async {
    final gate = Completer<void>();
    repository.refreshGate = gate.future;
    final seen = <RefreshProgress?>[];
    controller.progress.addListener(() => seen.add(controller.progress.value));
    expect(controller.progress.value, isNull);

    final run = controller.refreshAll();
    repository.lastOnProgress!(const RefreshProgress(0, 3));
    repository.lastOnProgress!(const RefreshProgress(1, 3));
    expect(controller.progress.value, const RefreshProgress(1, 3));
    unawaited(controller.refreshAll()); // shared: no second run, progress kept
    expect(repository.refreshAllCalls, 1);
    expect(controller.progress.value, const RefreshProgress(1, 3));

    gate.complete();
    await run;
    await pumpEventQueue();
    expect(controller.progress.value, isNull);
    expect(seen, [
      const RefreshProgress(0, 3),
      const RefreshProgress(1, 3),
      null,
    ]);
  });

  test('progress clears when the refresh throws', () async {
    final failing = _ThrowingRepository();
    final c = FeedRefreshController(failing, clock: () => now);
    await expectLater(c.refreshAll(), throwsStateError);
    await pumpEventQueue();
    expect(c.progress.value, isNull);
  });

  test('a forced refresh after the previous one finished runs again', () async {
    await controller.refreshAll();
    await controller.refreshAll();
    expect(repository.refreshAllCalls, 2);
  });

  test(
    'onlyIfStale skips a refresh that started under 15 minutes ago',
    () async {
      await controller.refreshAll(onlyIfStale: true);
      now = now.add(const Duration(minutes: 14, seconds: 59));
      final skipped = await controller.refreshAll(onlyIfStale: true);
      expect(skipped.newEpisodes, isEmpty);
      expect(skipped.failed, 0);
      expect(repository.refreshAllCalls, 1);
    },
  );

  test('onlyIfStale refreshes once 15 minutes have passed', () async {
    await controller.refreshAll(onlyIfStale: true);
    now = now.add(const Duration(minutes: 15));
    await controller.refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 2);
  });

  test('a forced refresh ignores staleness and restarts the clock', () async {
    await controller.refreshAll();
    now = now.add(const Duration(minutes: 10));
    await controller.refreshAll();
    now = now.add(const Duration(minutes: 10));
    await controller.refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 2);
  });

  test('the first onlyIfStale call always refreshes', () async {
    await controller.refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 1);
  });

  test(
    'an all-failed refresh does not count: the next stale check runs',
    () async {
      repository.refreshAllResult = const RefreshSummary(
        newEpisodes: [],
        failed: 3,
        attempted: 3,
      );
      await controller.refreshAll(onlyIfStale: true);
      now = now.add(const Duration(minutes: 1));
      await controller.refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 2);
    },
  );

  test('an all-failed run that reached the network counts', () async {
    repository.refreshAllResult = const RefreshSummary(
      newEpisodes: [],
      failed: 1,
      attempted: 1,
      reachedNetwork: true,
    );
    await controller.refreshAll(onlyIfStale: true);
    now = now.add(const Duration(minutes: 1));
    await controller.refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 1);
  });

  test('a partly failed refresh counts', () async {
    repository.refreshAllResult = const RefreshSummary(
      newEpisodes: [],
      failed: 2,
      attempted: 3,
    );
    await controller.refreshAll(onlyIfStale: true);
    now = now.add(const Duration(minutes: 1));
    await controller.refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 1);
  });

  test('a refresh that attempted nothing counts', () async {
    await controller.refreshAll(onlyIfStale: true);
    now = now.add(const Duration(minutes: 1));
    await controller.refreshAll(onlyIfStale: true);
    expect(repository.refreshAllCalls, 1);
  });

  test('a refresh that throws does not count', () async {
    final failing = _ThrowingRepository();
    final c = FeedRefreshController(failing, clock: () => now);
    await c
        .refreshAll(onlyIfStale: true)
        .onError((_, _) => const RefreshSummary(newEpisodes: [], failed: 0));
    await c
        .refreshAll(onlyIfStale: true)
        .onError((_, _) => const RefreshSummary(newEpisodes: [], failed: 0));
    expect(failing.calls, 2);
  });

  test('a failing refresh does not block the next one', () async {
    final failing = _ThrowingRepository();
    final c = FeedRefreshController(failing, clock: () => now);
    await expectLater(c.refreshAll(), throwsStateError);
    await expectLater(c.refreshAll(), throwsStateError);
    expect(failing.calls, 2);
  });

  group('persistent stale marker (T3 of build-23)', () {
    late FakeRefreshStampStore stamp;

    FeedRefreshController start({FakeRefreshStampStore? store}) =>
        FeedRefreshController(
          repository,
          clock: () => now,
          stampStore: store ?? stamp,
        );

    setUp(() {
      stamp = FakeRefreshStampStore();
      // The default run fetched some feeds.
      repository.refreshAllResult = const RefreshSummary(
        newEpisodes: [],
        failed: 0,
        attempted: 3,
      );
    });

    test('a cold start within staleAfter of the last refresh does not '
        'refresh', () async {
      await start().refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
      expect(stamp.value, now);

      // A new process: a new controller over the same stored marker.
      now = now.add(const Duration(minutes: 14, seconds: 59));
      final skipped = await start().refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
      expect(skipped.newEpisodes, isEmpty);
      expect(skipped.failed, 0);
    });

    test(
      'a cold start after staleAfter refreshes and moves the marker',
      () async {
        await start().refreshAll(onlyIfStale: true);
        now = now.add(FeedRefreshController.staleAfter);
        await start().refreshAll(onlyIfStale: true);
        expect(repository.refreshAllCalls, 2);
        expect(stamp.value, now);
      },
    );

    test('a cold start with no marker refreshes', () async {
      await start().refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
    });

    test('pull-to-refresh is never skipped by the stored marker', () async {
      await start().refreshAll(onlyIfStale: true);
      await start().refreshAll();
      expect(repository.refreshAllCalls, 2);
    });

    test('concurrent stale checks at start share one refresh', () async {
      final c = start();
      final gate = Completer<void>();
      repository.refreshGate = gate.future;
      final a = c.refreshAll(onlyIfStale: true);
      final b = c.refreshAll(onlyIfStale: true);
      await pumpEventQueue();
      gate.complete();
      await Future.wait([a, b]);
      expect(repository.refreshAllCalls, 1);
    });

    test('a refresh that did not reach the network does not move the '
        'marker', () async {
      repository.refreshAllResult = const RefreshSummary(
        newEpisodes: [],
        failed: 2,
        attempted: 2,
      );
      await start().refreshAll(onlyIfStale: true);
      expect(stamp.value, isNull);
      await start().refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 2);
    });

    test('a marker from the future is ignored (clock set back)', () async {
      stamp.value = now.add(const Duration(days: 2));
      await start().refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
    });

    test('an unreadable marker means stale; an unwritable one does not fail '
        'the refresh', () async {
      stamp.failReads = true;
      stamp.failWrites = true;
      final summary = await start().refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
      expect(summary.failed, 0);
      // Still stale in memory rules: a second start in the same process skips.
    });

    test('the staleness inside one process still holds with a store', () async {
      final c = start();
      await c.refreshAll(onlyIfStale: true);
      now = now.add(const Duration(minutes: 14));
      await c.refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
    });
  });

  group('auto-downloads after a foreground refresh (S11)', () {
    late int afterRefresh;
    late FeedRefreshController hooked;
    final feed = Uri.parse('https://a.example.com/feed');

    setUp(() {
      afterRefresh = 0;
      hooked = FeedRefreshController(
        repository,
        clock: () => now,
        onRefreshed: () async {
          afterRefresh++;
        },
      );
    });

    test('refreshAll runs the hook once it finished', () async {
      await hooked.refreshAll();
      expect(afterRefresh, 1);
    });

    test('a refreshAll shared by several callers runs the hook once', () async {
      final gate = Completer<void>();
      repository.refreshGate = gate.future;
      final first = hooked.refreshAll();
      final second = hooked.refreshAll();
      gate.complete();
      await Future.wait([first, second]);
      expect(afterRefresh, 1);
    });

    test('a skipped (not stale) refresh does not run the hook', () async {
      await hooked.refreshAll(onlyIfStale: true);
      await hooked.refreshAll(onlyIfStale: true);
      expect(repository.refreshAllCalls, 1);
      expect(afterRefresh, 1);
    });

    test('a single-feed refresh passes the arguments through, returns the '
        'new episodes and runs the hook', () async {
      final episode = Episode(
        guid: 'n',
        title: 'N',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/n.mp3')),
      );
      await repository.subscribe(feed);
      repository.refreshedPodcast = Podcast(
        feedUrl: feed,
        title: 'Fake podcast',
        episodes: [episode],
      );
      const login = FeedCredentials(username: 'u', password: 'p');
      final result = await hooked.refresh(feed, credentials: login);
      expect(result.map((e) => e.guid), ['n']);
      expect(repository.refreshCalls.single.feedUrl, feed);
      expect(repository.refreshCalls.single.credentials, login);
      expect(afterRefresh, 1);
    });

    test(
      'a failed single-feed refresh rethrows and does not run the hook',
      () async {
        repository.refreshFailure = (_) =>
            const FeedFetchException(FeedFetchErrorKind.network, 'down');
        await expectLater(
          hooked.refresh(feed),
          throwsA(isA<FeedFetchException>()),
        );
        expect(afterRefresh, 0);
      },
    );

    test('a hook that throws does not fail the refresh', () async {
      final failing = FeedRefreshController(
        repository,
        clock: () => now,
        onRefreshed: () async => throw StateError('boom'),
      );
      expect((await failing.refreshAll()).failed, 0);
      await failing.refresh(feed);
      await pumpEventQueue();
    });

    test('without a hook nothing changes', () async {
      await controller.refresh(feed);
      expect((await controller.refreshAll()).failed, 0);
    });
  });
}

class _ThrowingRepository extends FakePodcastRepository {
  int calls = 0;

  @override
  Future<RefreshSummary> refreshAll({
    void Function(RefreshProgress progress)? onProgress,
  }) async {
    calls++;
    throw StateError('db');
  }
}
