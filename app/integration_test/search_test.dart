// End-to-end search on a simulator or device. Needs network access:
//
//   flutter test integration_test/search_test.dart -d <device-id>
//
// Without --dart-define=BLACKHOLECAST_API_URL the app searches iTunes
// directly, which is what this test exercises.
import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) fail('Timed out after $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('search by name and subscribe from the results', (tester) async {
    final container = ProviderContainer(overrides: await bootstrapAudio());
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const BlackholeCastApp(locale: Locale('en')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'planet money');

    final result = find.widgetWithText(ListTile, 'Planet Money');
    await _pumpUntil(tester, () => result.evaluate().isNotEmpty);
    debugPrint('BLACKHOLECAST_SEARCH_RESULTS');

    // Search text shows results only: no URL controls.
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(FilledButton), findsNothing);

    await tester.tap(
      find.descendant(
        of: result.first,
        matching: find.widgetWithText(OutlinedButton, 'Subscribe'),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.byType(PodcastScreen).evaluate().isNotEmpty,
    );

    final subscriptions = await container
        .read(podcastRepositoryProvider)
        .watchSubscriptions()
        .first;
    expect(subscriptions.map((p) => p.title), contains('Planet Money'));
  });
}
