import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/shell/now_playing_column.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

// Player "more" menu (T1, S1-S4): the shared episode actions menu from a
// visible button in the full player and the compact player window, and from a
// right-click on the compact artwork.

final l10n = lookupAppLocalizations(const Locale('en'));

final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
final more = find.byKey(const ValueKey('player-more'));
final transcribe = find.text(l10n.transcribeEpisodeAction);

Future<void> pump(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    player: player,
    overrides: [
      platformServicesProvider.overrideWithValue(
        platformServicesFor(TargetPlatform.iOS),
      ),
    ],
  );
  player.emit(
    PlaybackState(
      podcast: alpha,
      episode: alpha.episodes.single,
      playing: true,
      duration: const Duration(minutes: 60),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openCompact(WidgetTester tester) async {
  await pump(tester, 1300);
  await tester.tap(
    find.descendant(
      of: find.byType(NowPlayingColumn),
      matching: find.byTooltip(l10n.shellPlayerOnlyEnter),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('player-only')), findsOneWidget);
}

void main() {
  testWidgets('full player: the more button opens the episode actions', (
    tester,
  ) async {
    await pump(tester, 700);
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byTooltip(l10n.playerMoreActions), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(transcribe, findsOneWidget);
    expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
    expect(find.text(l10n.episodeDownload), findsOneWidget);
  });

  testWidgets('compact player: the more button opens the episode actions', (
    tester,
  ) async {
    await openCompact(tester);
    expect(find.byTooltip(l10n.playerSpeed), findsOneWidget);
    expect(find.byTooltip(l10n.playerSleepTimer), findsOneWidget);
    expect(find.byTooltip(l10n.playerMoreActions), findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(transcribe, findsOneWidget);
    expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
  });

  testWidgets('compact player: a right-click on the artwork opens the same '
      'menu', (tester) async {
    await openCompact(tester);
    await tester.tap(
      find.byKey(const ValueKey('player-ring')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(transcribe, findsOneWidget);
    expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
  });

  testWidgets('the right-click on the Now Playing artwork still opens it', (
    tester,
  ) async {
    await pump(tester, 1300);
    await tester.tap(
      find.byKey(const ValueKey('now-playing-open')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(transcribe, findsOneWidget);
  });

  testWidgets('the full player has no ⋮ menu: ⋯ is the only one and keeps '
      'Archive', (tester) async {
    await pump(tester, 700);
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byTooltip(l10n.moreOptions), findsNothing);
    expect(find.byIcon(Icons.more_vert), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text(l10n.episodeMenuArchive), findsOneWidget);
  });

  testWidgets('compact player at the minimum window height (360x480) shows '
      'the more button, opens it and does not overflow', (tester) async {
    await openCompact(tester);
    tester.view.physicalSize = const Size(360, 480);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(more, findsOneWidget);
    final box = tester.getRect(more);
    expect(box.top, greaterThanOrEqualTo(0));
    expect(box.bottom, lessThanOrEqualTo(480));
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(transcribe, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
