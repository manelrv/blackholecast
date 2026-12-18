import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

void main() {
  group('localDayProvider', () {
    testWidgets('renews at the next local midnight', (tester) async {
      var now = DateTime(2026, 11, 24, 23, 59);
      final container = ProviderContainer(
        overrides: [homeClockProvider.overrideWithValue(() => now)],
      );
      addTearDown(container.dispose);
      final days = <DateTime>[];
      container.listen(localDayProvider, (_, day) => days.add(day));

      expect(container.read(localDayProvider), DateTime(2026, 11, 24));

      now = now.add(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 1));

      expect(container.read(localDayProvider), DateTime(2026, 11, 25));
      expect(days, [DateTime(2026, 11, 25)]);
      container.dispose();
    });

    test('renew() takes the new day when the clock moved on', () {
      var now = DateTime(2026, 11, 24, 22);
      final container = ProviderContainer(
        overrides: [homeClockProvider.overrideWithValue(() => now)],
      );
      addTearDown(container.dispose);
      container.listen(localDayProvider, (_, _) {});
      expect(container.read(localDayProvider), DateTime(2026, 11, 24));

      now = DateTime(2026, 11, 25, 8);
      container.read(localDayProvider.notifier).renew();

      expect(container.read(localDayProvider), DateTime(2026, 11, 25));
    });

    test('a plain container, without a Flutter binding, reads and disposes '
        'it', () {
      final container = ProviderContainer();
      expect(container.read(localDayProvider), isA<DateTime>());
      container.dispose();
    });

    testWidgets('does not notify when renewing within the same day', (
      tester,
    ) async {
      var now = DateTime(2026, 11, 24, 10);
      final container = ProviderContainer(
        overrides: [homeClockProvider.overrideWithValue(() => now)],
      );
      addTearDown(container.dispose);
      var notifications = 0;
      container.listen(localDayProvider, (_, _) => notifications++);

      now = DateTime(2026, 11, 24, 18);
      container.read(localDayProvider.notifier).renew();
      await tester.pump(const Duration(hours: 1));

      expect(container.read(localDayProvider), DateTime(2026, 11, 24));
      expect(notifications, 0);
      container.dispose();
    });

    test('a day change reloads the subscriptions and keeps the previous list '
        'meanwhile', () async {
      var now = DateTime(2026, 11, 24, 22);
      final container = ProviderContainer(
        overrides: [
          homeClockProvider.overrideWithValue(() => now),
          podcastRepositoryProvider.overrideWithValue(
            FakePodcastRepository([podcastOf('Alpha')]),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(subscriptionsProvider, (_, _) {});
      await container.read(subscriptionsProvider.future);

      now = DateTime(2026, 11, 25, 8);
      container.read(localDayProvider.notifier).renew();

      final during = container.read(subscriptionsProvider);
      expect(during.isLoading, isTrue);
      expect(during.value?.map((p) => p.title), ['Alpha']);
      await container.read(subscriptionsProvider.future);
      expect(container.read(subscriptionsProvider).value?.map((p) => p.title), [
        'Alpha',
      ]);
    });
  });
}
