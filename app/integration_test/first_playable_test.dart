// End-to-end smoke test on a simulator or device. Needs network access:
//
//   flutter test integration_test -d <device-id>
//
// Not part of `flutter test`, which stays offline.
import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Podcasting 2.0 feed with real audio, transcripts and chapters.
const _feedUrl = 'https://feeds.podcastindex.org/pc20.xml';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 60),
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

  testWidgets('subscribe by URL, open the podcast and play an episode', (
    tester,
  ) async {
    // The same wiring as main: platform audio service, shared player.
    final container = ProviderContainer(overrides: await bootstrapAudio());
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const BlackholeCastApp(locale: Locale('es')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, _feedUrl);
    // The URL controls appear once the text looks like a URL.
    await tester.pump();
    await tester.tap(find.byType(FilledButton));

    // Subscribing opens the podcast screen with its episodes.
    final episodes = find.descendant(
      of: find.byType(PodcastScreen),
      matching: find.byType(ListTile),
    );
    await _pumpUntil(tester, () => episodes.evaluate().isNotEmpty);
    // Let the route transition finish before tapping.
    await Future<void>.delayed(const Duration(seconds: 1));
    await tester.pump();
    await tester.tap(episodes.first);

    PlaybackState state() => container.read(episodePlayerProvider).state;
    await _pumpUntil(
      tester,
      () => state().playing && state().position > const Duration(seconds: 2),
    );
    expect(state().error, isNull);
    expect(state().episode, isNotNull);

    // Marker for the screenshot step; keep playing for a few seconds.
    debugPrint('BLACKHOLECAST_PLAYING ${state().episode!.title}');
    await Future<void>.delayed(const Duration(seconds: 8));
    await tester.pump();
    expect(state().playing, isTrue);

    // The system side mirrors the player.
    final handler = container.read(audioHandlerProvider);
    expect(handler.playbackState.value.playing, isTrue);
    expect(handler.mediaItem.value?.title, state().episode!.title);
  });
}
