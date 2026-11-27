import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

Future<void> openPlayer(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  final player = FakeEpisodePlayer();
  await pumpApp(tester, FakePodcastRepository([alpha]), player: player);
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
  Navigator.of(
    tester.element(find.byType(Scaffold).first),
    rootNavigator: true,
  ).push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen()));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('wide window: content capped near 600 dp and centred', (
    tester,
  ) async {
    await openPlayer(tester, 1400);
    expect(tester.takeException(), isNull);
    final screen = find.byType(PlayerScreen);
    final bar = tester.getRect(
      find.descendant(of: screen, matching: find.byType(Slider)),
    );
    final transport = tester.getRect(
      find.descendant(
        of: screen,
        matching: find.byTooltip(l10n.playerNextEpisode),
      ),
    );
    final left = tester.getRect(
      find.descendant(
        of: screen,
        matching: find.byTooltip(l10n.playerRestartEpisode),
      ),
    );
    expect(bar.width, lessThanOrEqualTo(600));
    expect(transport.right - left.left, lessThanOrEqualTo(600));
    expect((bar.center.dx - 700).abs(), lessThan(2));
    // The app bar keeps the full width: the queue button is at the far end.
    final queue = tester.getRect(find.byTooltip(l10n.queueOpen));
    expect(queue.right, greaterThan(1300));
  });

  testWidgets('phone width: unchanged, edge to edge', (tester) async {
    await openPlayer(tester, 390);
    final bar = tester.getRect(
      find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byType(Slider),
      ),
    );
    expect(bar.width, greaterThan(390 - 2 * 24 - 1));
    expect(bar.width, lessThanOrEqualTo(390));
  });
}
