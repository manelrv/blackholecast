import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The legal way back from paused: hidden, inactive, then resumed.
void _suspendAndResume(WidgetTester tester) {
  final binding = tester.binding;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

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

    testWidgets('renews when the app resumes, as no timer runs suspended', (
      tester,
    ) async {
      var now = DateTime(2026, 11, 24, 22);
      final container = ProviderContainer(
        overrides: [homeClockProvider.overrideWithValue(() => now)],
      );
      addTearDown(container.dispose);
      container.listen(localDayProvider, (_, _) {});
      expect(container.read(localDayProvider), DateTime(2026, 11, 24));

      now = DateTime(2026, 11, 25, 8);
      _suspendAndResume(tester);

      expect(container.read(localDayProvider), DateTime(2026, 11, 25));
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
      _suspendAndResume(tester);
      await tester.pump(const Duration(hours: 1));

      expect(container.read(localDayProvider), DateTime(2026, 11, 24));
      expect(notifications, 0);
      container.dispose();
    });
  });
}
