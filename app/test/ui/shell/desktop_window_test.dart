import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
final enter = find.byTooltip('Mini player');
final exit = find.byKey(const ValueKey('player-only-exit'));
final keepOnTop = find.byKey(const ValueKey('player-only-keep-on-top'));

Future<FakeEpisodePlayer> pump(
  WidgetTester tester, {
  FakeDesktopWindow? window,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1300, 900);
  addTearDown(tester.view.reset);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    player: player,
    overrides: [
      if (window != null) desktopWindowProvider.overrideWithValue(window),
    ],
  );
  player.emit(
    PlaybackState(
      podcast: alpha,
      episode: alpha.episodes.single,
      playing: true,
      duration: const Duration(minutes: 60),
      position: const Duration(minutes: 10),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

void main() {
  testWidgets('entering player-only shrinks the window, exiting restores it '
      'and turns keep-on-top off', (tester) async {
    final window = FakeDesktopWindow();
    await pump(tester, window: window);
    await tester.tap(enter.first);
    await tester.pumpAndSettle();
    expect(window.calls, ['playerOnly:true']);
    await tester.tap(keepOnTop);
    await tester.pumpAndSettle();
    expect(window.calls.last, 'onTop:true');
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(window.calls.sublist(2), ['onTop:false', 'playerOnly:false']);
  });

  testWidgets('Escape leaves it the same way', (tester) async {
    final window = FakeDesktopWindow();
    await pump(tester, window: window);
    await tester.tap(enter.first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(window.calls, [
      'playerOnly:true',
      'onTop:false',
      'playerOnly:false',
    ]);
  });

  testWidgets('keep-on-top toggles on and off', (tester) async {
    final window = FakeDesktopWindow();
    await pump(tester, window: window);
    await tester.tap(enter.first);
    await tester.pumpAndSettle();
    await tester.tap(keepOnTop);
    await tester.tap(keepOnTop);
    expect(window.calls.sublist(1), ['onTop:true', 'onTop:false']);
  });

  testWidgets('without a desktop window: no keep-on-top button, no calls, '
      'the mode still works', (tester) async {
    await pump(tester);
    await tester.tap(enter.first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-only')), findsOneWidget);
    expect(keepOnTop, findsNothing);
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-only')), findsNothing);
  });
}
