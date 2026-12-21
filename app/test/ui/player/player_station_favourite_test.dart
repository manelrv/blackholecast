import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));
const station = RadioStation(
  id: 'uuid-1',
  name: 'Radio Uno',
  streamUrl: 'https://live.test/uno',
);
final favourite = find.byKey(const ValueKey('player-station-fav'));

/// The favourite heart of the radio player: the existing favourites store.
void main() {
  late FakeEpisodePlayer player;

  Future<void> openStationPlayer(
    WidgetTester tester,
    FakeRadioFavouritesRepository favourites,
  ) async {
    player = FakeEpisodePlayer();
    await pumpApp(
      tester,
      FakePodcastRepository([podcastOf('Alpha')]),
      player: player,
      radioFavourites: favourites,
    );
    await player.playStation(station);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
  }

  IconData iconOf(WidgetTester tester) =>
      (tester.widget<IconButton>(favourite).icon as Icon).icon!;

  testWidgets('a station that is not a favourite: outlined heart, adds it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final favourites = FakeRadioFavouritesRepository();
    await openStationPlayer(tester, favourites);

    expect(iconOf(tester), Icons.favorite_border);
    expect(
      tester.widget<IconButton>(favourite).tooltip,
      l10n.radioFavouriteAdd('Radio Uno'),
    );
    expect(
      tester.getSemantics(favourite),
      isSemantics(tooltip: l10n.radioFavouriteAdd('Radio Uno'), isButton: true),
    );

    await tester.tap(favourite);
    await tester.pumpAndSettle();

    expect(favourites.current.map((f) => f.id), ['uuid-1']);
    expect(iconOf(tester), Icons.favorite);
    expect(
      tester.widget<IconButton>(favourite).tooltip,
      l10n.radioFavouriteRemove('Radio Uno'),
    );
    semantics.dispose();
  });

  testWidgets('a favourite station: filled heart, removes it', (tester) async {
    final semantics = tester.ensureSemantics();
    final favourites = FakeRadioFavouritesRepository([
      FavouriteStation.of(station),
    ]);
    await openStationPlayer(tester, favourites);

    expect(iconOf(tester), Icons.favorite);
    expect(
      tester.getSemantics(favourite),
      isSemantics(
        tooltip: l10n.radioFavouriteRemove('Radio Uno'),
        isButton: true,
      ),
    );

    await tester.tap(favourite);
    await tester.pumpAndSettle();

    expect(favourites.current, isEmpty);
    expect(iconOf(tester), Icons.favorite_border);
    semantics.dispose();
  });

  testWidgets('an episode in the player has no station heart', (tester) async {
    final alpha = podcastOf(
      'Alpha',
      episodes: [
        Episode(
          guid: 'Pilot',
          title: 'Pilot',
          enclosure: Enclosure(url: Uri.parse('https://cdn.test/p.mp3')),
          duration: const Duration(hours: 1),
        ),
      ],
    );
    player = FakeEpisodePlayer();
    await pumpApp(tester, FakePodcastRepository([alpha]), player: player);
    await player.play(alpha, alpha.episodes.single);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(favourite, findsNothing);
  });
}
