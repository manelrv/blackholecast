import 'package:blackholecast/app/refresh_on_resume.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';

void main() {
  group('periodicRefreshFor', () {
    test('Linux refreshes while the app is open, as often as a refresh goes '
        'stale: no background task there', () {
      expect(
        periodicRefreshFor(TargetPlatform.linux),
        FeedRefreshController.staleAfter,
      );
    });

    test('every other platform keeps refreshing on start and resume only', () {
      for (final p in TargetPlatform.values) {
        if (p == TargetPlatform.linux) continue;
        expect(periodicRefreshFor(p), isNull, reason: '$p');
      }
    });
  });

  group('RefreshOnResume', () {
    late FakePodcastRepository repo;
    late DateTime now;

    Future<void> pump(WidgetTester tester, {Duration? every}) async {
      repo = FakePodcastRepository([]);
      now = DateTime.utc(2026, 3, 1, 12);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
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
      await tester.pump();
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
  });
}
