import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/pump_app.dart';

final _en = lookupAppLocalizations(const Locale('en'));

FavouriteStation _fav(String id, {String? favicon}) => FavouriteStation(
  id: id,
  name: 'Station $id',
  streamUrl: 'https://live.test/$id',
  favicon: favicon,
  countryCode: 'ES',
);

final _title = find.byKey(const ValueKey('home-stations-title'));

Future<(FakeRadioFavouritesRepository, List<RadioStation>, FakeEpisodePlayer)>
_open(
  WidgetTester tester, {
  List<FavouriteStation> favourites = const [],
  String locale = 'en',
}) async {
  final repo = FakeRadioFavouritesRepository(favourites);
  final tapped = <RadioStation>[];
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    tab: ShellTab.home,
    locale: locale,
    radioFavourites: repo,
    player: player,
    overrides: [stationTapProvider.overrideWithValue(tapped.add)],
  );
  return (repo, tapped, player);
}

void main() {
  testWidgets('the row is hidden when there are no favourites', (tester) async {
    await _open(tester);
    expect(_title, findsNothing);
    expect(find.text(_en.homeStationsTitle), findsNothing);
  });

  testWidgets('shows the favourites in the user order under "Your stations"', (
    tester,
  ) async {
    await _open(tester, favourites: [_fav('b'), _fav('a'), _fav('c')]);
    expect(_title, findsOneWidget);
    expect(find.text(_en.homeStationsTitle), findsOneWidget);
    final x = [
      for (final id in ['b', 'a', 'c'])
        tester.getTopLeft(find.byKey(ValueKey('home-station-$id'))).dx,
    ];
    expect(x, [...x]..sort());
    expect(find.text('Station b'), findsOneWidget);
  });

  testWidgets('a tap plays the station from its snapshot', (tester) async {
    final (_, tapped, _) = await _open(tester, favourites: [_fav('a')]);
    await tester.tap(find.text('Station a'));
    expect(tapped.single.id, 'a');
    expect(tapped.single.streamUrl, 'https://live.test/a');
    expect(tapped.single.name, 'Station a');
  });

  testWidgets('a station without a logo shows the radio placeholder, one '
      'with a logo the image', (tester) async {
    await _open(
      tester,
      favourites: [
        _fav('a'),
        _fav('b', favicon: 'https://img.test/b.png'),
      ],
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-station-a')),
        matching: find.byIcon(Icons.radio),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-station-b')),
        matching: find.byType(CachedNetworkImage),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the station playing is marked Live', (tester) async {
    final (_, _, player) = await _open(
      tester,
      favourites: [_fav('a'), _fav('b')],
    );
    await player.playStation(_fav('a').toStation());
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-station-a')),
        matching: find.text(_en.playerLive),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-station-b')),
        matching: find.text(_en.playerLive),
      ),
      findsNothing,
    );
  });

  testWidgets('removing the last favourite hides the row; adding one shows '
      'it', (tester) async {
    final (repo, _, _) = await _open(tester, favourites: [_fav('a')]);
    expect(_title, findsOneWidget);
    await repo.remove('a');
    await tester.pumpAndSettle();
    expect(_title, findsNothing);
    await repo.add(_fav('z'));
    await tester.pumpAndSettle();
    expect(_title, findsOneWidget);
    expect(find.text('Station z'), findsOneWidget);
  });

  testWidgets('is named in Spanish and Catalan', (tester) async {
    await _open(tester, favourites: [_fav('a')], locale: 'es');
    expect(find.text('Tus emisoras'), findsOneWidget);
    await _open(tester, favourites: [_fav('a')], locale: 'ca');
    expect(find.text('Les teves emissores'), findsOneWidget);
  });
}
