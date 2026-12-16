import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

const station = RadioStation(
  id: 'a',
  name: 'A',
  streamUrl: 'https://radio.test/a',
);

/// Desktop player-only mode with a live station (T3, S4.6).
void main() {
  testWidgets('a live station has no bookmark button in player-only mode', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1300, 900);
    addTearDown(tester.view.reset);
    final player = FakeEpisodePlayer();
    await pumpApp(tester, FakePodcastRepository([]), player: player);
    await player.playStation(station);
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.byTooltip(l10n.shellPlayerOnlyEnter));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-only')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-bookmark')), findsNothing);
  });
}
