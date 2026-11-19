import 'dart:async';

import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';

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
}

class _ThrowingRepository extends FakePodcastRepository {
  int calls = 0;

  @override
  Future<RefreshSummary> refreshAll() async {
    calls++;
    throw StateError('db');
  }
}
