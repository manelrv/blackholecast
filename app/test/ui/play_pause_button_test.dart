import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';

/// Brief buffering after a seek swaps the icon for a spinner; the button must
/// keep its size so the screen around it does not jump.
void main() {
  Future<Size> sizeFor(
    WidgetTester tester,
    PlaybackState state,
    double size,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: PlayPauseButton(
              state: state,
              player: FakeEpisodePlayer(),
              size: size,
            ),
          ),
        ),
      ),
    );
    return tester.getSize(find.byType(PlayPauseButton));
  }

  for (final size in [24.0, 48.0]) {
    testWidgets('keeps its size while loading (icon size $size)', (
      tester,
    ) async {
      const ready = PlaybackState(playing: true);
      const loading = PlaybackState(playing: true, loading: true);

      final readySize = await sizeFor(tester, ready, size);
      final loadingSize = await sizeFor(tester, loading, size);

      expect(loadingSize, readySize);
    });
  }

  Future<void> pumpButton(WidgetTester tester, PlaybackState state) =>
      tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: PlayPauseButton(
                state: state,
                player: FakeEpisodePlayer(),
                size: 48,
              ),
            ),
          ),
        ),
      );

  final spinner = find.byType(CircularProgressIndicator);
  final pause = find.byIcon(Icons.pause);

  testWidgets('short buffering keeps the icon (no spinner flash)', (
    tester,
  ) async {
    await pumpButton(tester, const PlaybackState(playing: true));
    await pumpButton(tester, const PlaybackState(playing: true, loading: true));
    await tester.pump(
      PlayPauseButton.spinnerDelay - const Duration(milliseconds: 50),
    );
    expect(spinner, findsNothing);
    expect(pause, findsOneWidget);

    await pumpButton(tester, const PlaybackState(playing: true));
    await tester.pump(PlayPauseButton.spinnerDelay);
    expect(spinner, findsNothing);
    expect(pause, findsOneWidget);
  });

  testWidgets('long loading shows the spinner after the delay', (tester) async {
    await pumpButton(tester, const PlaybackState(playing: true, loading: true));
    expect(spinner, findsNothing);
    await tester.pump(PlayPauseButton.spinnerDelay);
    expect(spinner, findsOneWidget);

    await pumpButton(tester, const PlaybackState(playing: true));
    await tester.pump();
    expect(spinner, findsNothing);
    expect(pause, findsOneWidget);
  });
}
