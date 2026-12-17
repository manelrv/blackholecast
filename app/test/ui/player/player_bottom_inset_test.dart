import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// The full player under a system navigation bar [inset] dp tall (Android
/// draws edge to edge from targetSdk 35; iOS has the home indicator).
Future<void> openPlayer(WidgetTester tester, {required double inset}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.padding = FakeViewPadding(bottom: inset);
  tester.view.viewPadding = FakeViewPadding(bottom: inset);
  addTearDown(tester.view.reset);
  final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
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
  testWidgets(
    'bottom bar sits above the system navigation bar and is tappable',
    (tester) async {
      const inset = 48.0;
      await openPlayer(tester, inset: inset);
      expect(tester.takeException(), isNull);
      final sleep = find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byTooltip(l10n.playerSleepTimer),
      );
      final rect = tester.getRect(sleep);
      expect(rect.bottom, lessThanOrEqualTo(844 - inset));
      // Hit-testable at its centre: the tap reaches the button (opens a sheet).
      await tester.tap(sleep);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
    },
  );

  testWidgets('no inset: bar keeps its place (no extra padding)', (
    tester,
  ) async {
    await openPlayer(tester, inset: 0);
    final rect = tester.getRect(
      find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byTooltip(l10n.playerSleepTimer),
      ),
    );
    expect(rect.bottom, greaterThan(844 - 80));
  });
}
