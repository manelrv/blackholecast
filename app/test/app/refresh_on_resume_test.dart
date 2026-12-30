import 'dart:async';

import 'package:blackholecast/app/refresh_on_resume.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';

void main() {
  group('periodicRefreshFor', () {
    test('Linux and Windows tick more often than a refresh goes stale, so the '
        'staleness rule and not the timer phase decides: no background task '
        'there', () {
      for (final p in [TargetPlatform.linux, TargetPlatform.windows]) {
        final every = periodicRefreshFor(p)!;
        expect(every, lessThan(FeedRefreshController.staleAfter), reason: '$p');
        expect(every, greaterThan(Duration.zero), reason: '$p');
      }
    });

    test('every other platform keeps refreshing on start and resume only', () {
      for (final p in TargetPlatform.values) {
        if (p == TargetPlatform.linux || p == TargetPlatform.windows) continue;
        expect(periodicRefreshFor(p), isNull, reason: '$p');
      }
    });
  });

  group('RefreshOnResume', () {
    late FakePodcastRepository repo;

    /// The start refresh follows the first subscriptions emission, which
    /// takes a few event-loop turns.
    Future<void> flushStart(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    late DateTime now;

    Future<void> pump(WidgetTester tester, {Duration? every}) async {
      repo = FakePodcastRepository([]);
      now = DateTime.utc(2026, 3, 1, 12);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repo),
            feedRefreshControllerProvider.overrideWithValue(
              FeedRefreshController(repo, clock: () => now),
            ),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: RefreshOnResume(every: every, child: const SizedBox()),
          ),
        ),
      );
      await flushStart(tester);
    }

    testWidgets('with an interval, refreshes again when it passes and the '
        'last refresh is stale', (tester) async {
      await pump(tester, every: const Duration(minutes: 15));
      expect(repo.refreshAllCalls, 1);

      // Not stale yet: the tick does nothing.
      now = now.add(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 5));
      expect(repo.refreshAllCalls, 1);

      now = now.add(const Duration(minutes: 10));
      await tester.pump(const Duration(minutes: 10));
      expect(repo.refreshAllCalls, 2);
    });

    testWidgets('on the Linux period, a first refresh a moment after the '
        'timer started is followed by one within a minute of going stale', (
      tester,
    ) async {
      repo = FakePodcastRepository([]);
      final start = DateTime.utc(2026, 3, 1, 12);
      // The first refresh runs in the post-frame callback, after the timer
      // started: a little later on the real clock.
      now = start.add(const Duration(seconds: 2));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repo),
            feedRefreshControllerProvider.overrideWithValue(
              FeedRefreshController(repo, clock: () => now),
            ),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: RefreshOnResume(
              every: periodicRefreshFor(TargetPlatform.linux),
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await flushStart(tester);
      expect(repo.refreshAllCalls, 1);

      for (var m = 1; m <= 16; m++) {
        now = start.add(Duration(minutes: m));
        await tester.pump(const Duration(minutes: 1));
      }
      expect(repo.refreshAllCalls, 2);
    });

    testWidgets('the start refresh waits for the first subscriptions emission, '
        'so Home reads the stored data before any refresh writes (T2 of '
        'build-23)', (tester) async {
      repo = FakePodcastRepository([]);
      final stored = StreamController<List<Podcast>>();
      addTearDown(stored.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repo),
            subscriptionsProvider.overrideWith((ref) => stored.stream),
            feedRefreshControllerProvider.overrideWithValue(
              FeedRefreshController(repo, clock: DateTime.now),
            ),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: const RefreshOnResume(child: SizedBox()),
          ),
        ),
      );
      await flushStart(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(repo.refreshAllCalls, 0);

      stored.add(const []);
      await flushStart(tester);
      expect(repo.refreshAllCalls, 1);
    });

    testWidgets('a failing subscriptions stream does not stop the refresh', (
      tester,
    ) async {
      repo = FakePodcastRepository([]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repo),
            subscriptionsProvider.overrideWith(
              (ref) => Stream<List<Podcast>>.error(StateError('db')),
            ),
            feedRefreshControllerProvider.overrideWithValue(
              FeedRefreshController(repo, clock: DateTime.now),
            ),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: const RefreshOnResume(child: SizedBox()),
          ),
        ),
      );
      await flushStart(tester);
      expect(repo.refreshAllCalls, 1);
    });

    testWidgets('without an interval, only the start refreshes', (
      tester,
    ) async {
      await pump(tester);
      now = now.add(const Duration(hours: 2));
      await tester.pump(const Duration(hours: 2));
      expect(repo.refreshAllCalls, 1);
    });

    testWidgets('the timer stops with the widget', (tester) async {
      await pump(tester, every: const Duration(minutes: 15));
      await tester.pumpWidget(const SizedBox());
      now = now.add(const Duration(hours: 1));
      await tester.pump(const Duration(hours: 1));
      expect(repo.refreshAllCalls, 1);
    });

    testWidgets('resuming renews the local day, as no timer runs suspended', (
      tester,
    ) async {
      repo = FakePodcastRepository([]);
      var clock = DateTime(2026, 11, 24, 22);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repo),
            feedRefreshControllerProvider.overrideWithValue(
              FeedRefreshController(repo, clock: () => clock),
            ),
            homeClockProvider.overrideWithValue(() => clock),
          ],
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Consumer(
              builder: (context, ref, _) {
                ref.watch(localDayProvider);
                return const RefreshOnResume(child: SizedBox());
              },
            ),
          ),
        ),
      );
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(RefreshOnResume)),
      );
      expect(container.read(localDayProvider), DateTime(2026, 11, 24));

      clock = DateTime(2026, 11, 25, 8);
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      expect(container.read(localDayProvider), DateTime(2026, 11, 25));
    });
  });
}
