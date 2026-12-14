import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_controls.dart';
import 'package:blackholecast/ui/player/player_cover.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// Review advisory (S3 of `odd/tasks/battery-and-scroll.md`): the position
/// ticks at about 5 Hz; only what shows the position may rebuild on a tick.
void main() {
  final podcast = podcastOf(
    'Alpha',
    episodes: [episodeOf('Pilot', duration: const Duration(minutes: 10))],
  );
  final episode = podcast.episodes.single;

  PlaybackState at(Duration position, {bool playing = true}) => PlaybackState(
    podcast: podcast,
    episode: episode,
    playing: playing,
    position: position,
    duration: episode.duration,
  );

  testWidgets('a position tick rebuilds only what shows the position', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 900);
    addTearDown(tester.view.reset);
    final player = FakeEpisodePlayer();
    await pumpApp(tester, FakePodcastRepository([podcast]), player: player);
    player.emit(at(Duration.zero));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();

    final builds = <String, int>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      builds[name] = (builds[name] ?? 0) + 1;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    for (var i = 1; i <= 10; i++) {
      player.emit(at(Duration(milliseconds: 200 * i)));
      await tester.pump();
    }

    for (final still in [
      'PlayerScreen',
      'MiniPlayer',
      'PlayerTransport',
      'PlayerSecondaryRow',
      'EffectsChip',
    ]) {
      expect(builds[still], isNull, reason: '$still rebuilt on a tick');
    }
    // The ticks did reach what shows the position.
    expect(builds['PlayerSeekBar'], greaterThanOrEqualTo(5));
    expect(builds['PlayerCover'], greaterThanOrEqualTo(5));

    // ... and it shows the new position.
    player.emit(at(const Duration(seconds: 30)));
    await tester.pump();
    await tester.pump();
    final slider = tester.widget<Slider>(
      find.descendant(
        of: find.byType(PlayerSeekBar),
        matching: find.byType(Slider),
      ),
    );
    expect(slider.value, 30000);
    expect(find.byType(PlayerCover), findsOneWidget);
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('the mini player rebuilds only its progress bar on a tick', (
    tester,
  ) async {
    final player = FakeEpisodePlayer();
    await pumpApp(tester, FakePodcastRepository([podcast]), player: player);
    player.emit(at(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayer), findsOneWidget);

    final builds = <String, int>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final name = element.widget.runtimeType.toString();
      builds[name] = (builds[name] ?? 0) + 1;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    for (var i = 1; i <= 10; i++) {
      player.emit(at(Duration(milliseconds: 200 * i)));
      await tester.pump();
    }
    expect(builds['MiniPlayer'], isNull, reason: 'MiniPlayer rebuilt');
    expect(builds['PlayPauseButton'], isNull, reason: 'button rebuilt');
    expect(builds['_MiniProgress'], greaterThanOrEqualTo(5));

    player.emit(at(const Duration(seconds: 30)));
    await tester.pump();
    await tester.pump();
    final bar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(bar.value, closeTo(0.05, 1e-9));
  });
}
