import 'dart:async';

import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_network_status.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/pump_app.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _es = lookupAppLocalizations(const Locale('es'));
final _ca = lookupAppLocalizations(const Locale('ca'));

FavouriteStation _fav(String id, {String? name}) => FavouriteStation(
  id: id,
  name: name ?? 'Fav $id',
  streamUrl: 'https://live.test/$id',
  countryCode: 'ES',
  languages: const ['ca'],
);

class _Open {
  _Open(this.api, this.favourites, this.store, this.tapped, this.player);
  final FakeRadioApi api;
  final FakeRadioFavouritesRepository favourites;
  final MemoryRadioCountryStore store;
  final List<RadioStation> tapped;
  final FakeEpisodePlayer player;
}

/// The Library with the Radio side open.
Future<_Open> _open(
  WidgetTester tester, {
  FakeRadioApi? api,
  List<FavouriteStation> favourites = const [],
  String? stored,
  String locale = 'en',
  String? region = 'ES',
  FakeNetworkStatus? network,
}) async {
  final radioApi = api ?? FakeRadioApi();
  final repo = FakeRadioFavouritesRepository(favourites);
  final store = MemoryRadioCountryStore(stored);
  final tapped = <RadioStation>[];
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    radioApi: radioApi,
    radioFavourites: repo,
    radioCountryStore: store,
    deviceRegion: region,
    network: network,
    player: player,
    overrides: [stationTapProvider.overrideWithValue(tapped.add)],
  );
  final l10n = switch (locale) {
    'es' => _es,
    'ca' => _ca,
    _ => _en,
  };
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('library-section')),
      matching: find.text(l10n.librarySectionRadio),
    ),
  );
  await tester.pumpAndSettle();
  return _Open(radioApi, repo, store, tapped, player);
}

Finder _row(String key) => find.byKey(ValueKey(key));

void main() {
  group('the switch', () {
    testWidgets('Podcasts | Radio: Podcasts is the one shown first and '
        'Radio replaces it', (tester) async {
      await pumpApp(tester, FakePodcastRepository());
      expect(find.byKey(const ValueKey('library-section')), findsOneWidget);
      expect(find.text(_en.librarySectionPodcasts), findsOneWidget);
      expect(find.text(_en.homeEmptyLibrary), findsOneWidget);
      expect(find.byKey(const ValueKey('radio-featured-header')), findsNothing);

      await tester.tap(find.text(_en.librarySectionRadio));
      await tester.pumpAndSettle();
      expect(find.text(_en.homeEmptyLibrary), findsNothing);
      expect(
        find.byKey(const ValueKey('radio-featured-header')),
        findsOneWidget,
      );

      await tester.tap(find.text(_en.librarySectionPodcasts));
      await tester.pumpAndSettle();
      expect(find.text(_en.homeEmptyLibrary), findsOneWidget);
    });

    testWidgets('is named in Spanish and Catalan', (tester) async {
      await pumpApp(tester, FakePodcastRepository(), locale: 'ca');
      expect(find.text('Ràdio'), findsOneWidget);
      expect(find.text('Pòdcasts'), findsWidgets);
    });
  });

  group('favourites', () {
    testWidgets('are listed in the user order under a counted header', (
      tester,
    ) async {
      await _open(
        tester,
        favourites: [_fav('b'), _fav('a'), _fav('c')],
        api: FakeRadioApi(),
      );
      expect(find.text(_en.radioFavouritesHeader(3)), findsOneWidget);
      final y = [
        for (final id in ['b', 'a', 'c'])
          tester.getTopLeft(_row('favourite-$id')).dy,
      ];
      expect(y, [...y]..sort());
      expect(find.text('Fav b'), findsOneWidget);
      // The first language is named, the country too.
      expect(find.text('Spain · Català'), findsNWidgets(3));
    });

    testWidgets('the count follows the language (ICU plural)', (tester) async {
      await _open(tester, favourites: [_fav('a')], locale: 'es');
      expect(find.text('1 emisora favorita'), findsOneWidget);
    });

    testWidgets('with none there is no favourites header, only Featured', (
      tester,
    ) async {
      await _open(tester);
      expect(
        find.byKey(const ValueKey('radio-favourites-header')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('radio-featured-header')),
        findsOneWidget,
      );
    });

    testWidgets('the heart removes a favourite', (tester) async {
      final open = await _open(tester, favourites: [_fav('a'), _fav('b')]);
      await tester.tap(find.byKey(const ValueKey('station-fav-a')));
      await tester.pumpAndSettle();
      expect([for (final f in open.favourites.current) f.id], ['b']);
      expect(_row('favourite-a'), findsNothing);
      expect(_row('favourite-b'), findsOneWidget);
    });

    testWidgets('dragging a handle moves the favourite (positions follow)', (
      tester,
    ) async {
      final open = await _open(
        tester,
        favourites: [_fav('a'), _fav('b'), _fav('c')],
      );
      final handle = find.descendant(
        of: _row('favourite-a'),
        matching: find.byIcon(Icons.drag_handle),
      );
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect([for (final f in open.favourites.current) f.id], ['b', 'a', 'c']);
      expect(
        tester.getTopLeft(_row('favourite-b')).dy,
        lessThan(tester.getTopLeft(_row('favourite-a')).dy),
      );
    });

    testWidgets('a single favourite has no handle', (tester) async {
      await _open(tester, favourites: [_fav('a')]);
      expect(find.byIcon(Icons.drag_handle), findsNothing);
    });

    testWidgets('a tap plays the station from its snapshot', (tester) async {
      final open = await _open(tester, favourites: [_fav('a')]);
      await tester.tap(find.text('Fav a'));
      expect(open.tapped.single.id, 'a');
      expect(open.tapped.single.streamUrl, 'https://live.test/a');
      expect(open.tapped.single.name, 'Fav a');
    });

    testWidgets('the station playing says Live, with the stream title', (
      tester,
    ) async {
      final open = await _open(tester, favourites: [_fav('a'), _fav('b')]);
      await open.player.playStation(_fav('a').toStation());
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _row('favourite-a'),
          matching: find.text(_en.playerLive),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _row('favourite-b'),
          matching: find.text('Spain · Català'),
        ),
        findsOneWidget,
      );

      open.player.emit(open.player.state.copyWith(liveTitle: 'Artist - Song'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _row('favourite-a'),
          matching: find.text('${_en.playerLive} · Artist - Song'),
        ),
        findsOneWidget,
      );
    });
  });

  group('featured', () {
    FakeRadioApi withFeatured([String country = 'ES']) => FakeRadioApi()
      ..featuredBy[country] = [
        stationOf('curated:rac1', name: 'RAC1'),
        stationOf('u2', name: 'Flaix', favicon: 'https://img.test/flaix.png'),
      ];

    testWidgets('asks the device region with the app language and lists the '
        'stations', (tester) async {
      final open = await _open(tester, api: withFeatured());
      expect(open.api.featuredCalls, [(country: 'ES', language: 'en')]);
      expect(find.text(_en.radioFeaturedHeader), findsOneWidget);
      expect(find.text('RAC1'), findsOneWidget);
      expect(find.text('Flaix'), findsOneWidget);
    });

    testWidgets('the Catalan app asks for Catalan and shows Destacades', (
      tester,
    ) async {
      final open = await _open(tester, api: withFeatured(), locale: 'ca');
      expect(open.api.featuredCalls.single.language, 'ca');
      expect(find.text('Destacades'), findsOneWidget);
    });

    testWidgets('a station without a logo shows the radio placeholder, one '
        'with a logo the image', (tester) async {
      await _open(tester, api: withFeatured());
      expect(
        find.descendant(
          of: _row('featured-curated:rac1'),
          matching: find.byKey(const ValueKey('station-logo-placeholder')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _row('featured-curated:rac1'),
          matching: find.byIcon(Icons.radio),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _row('featured-u2'),
          matching: find.byType(CachedNetworkImage),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a tap plays the station (stationTapProvider)', (tester) async {
      final open = await _open(tester, api: withFeatured());
      await tester.tap(find.text('RAC1'));
      expect(open.tapped.single.id, 'curated:rac1');
      expect(open.tapped.single.curated, isFalse);
    });

    testWidgets('the heart adds a station last, then removes it', (
      tester,
    ) async {
      final open = await _open(
        tester,
        api: withFeatured(),
        favourites: [_fav('a')],
      );
      final heart = find.byKey(const ValueKey('station-fav-curated:rac1'));
      expect(
        find.descendant(
          of: heart,
          matching: find.byIcon(Icons.favorite_border),
        ),
        findsOneWidget,
      );
      await tester.tap(heart);
      await tester.pumpAndSettle();
      expect(
        [for (final f in open.favourites.current) f.id],
        ['a', 'curated:rac1'],
      );
      expect(open.favourites.current.last.name, 'RAC1');
      expect(open.favourites.current.last.countryCode, 'ES');
      expect(
        find.descendant(of: heart, matching: find.byIcon(Icons.favorite)),
        findsWidgets,
      );
      expect(find.text(_en.radioFavouritesHeader(2)), findsOneWidget);

      await tester.tap(heart.first);
      await tester.pumpAndSettle();
      expect([for (final f in open.favourites.current) f.id], ['a']);
    });

    testWidgets('a station the server would refuse says so and is not added', (
      tester,
    ) async {
      final open = await _open(tester, api: withFeatured());
      open.favourites.refuseAdd = {FavouriteIssue.streamUrl};
      await tester.tap(find.byKey(const ValueKey('station-fav-curated:rac1')));
      await tester.pumpAndSettle();
      expect(find.text(_en.radioFavouriteSaveFailed), findsOneWidget);
      expect(open.favourites.current, isEmpty);
    });

    testWidgets('a country with nothing featured says so', (tester) async {
      await _open(tester, api: FakeRadioApi());
      expect(find.text(_en.radioFeaturedEmpty('Spain')), findsOneWidget);
    });

    testWidgets('shows a progress mark while the answer is awaited', (
      tester,
    ) async {
      final api = withFeatured();
      final gate = Completer<void>();
      api.featuredGate = gate.future;
      await pumpApp(tester, FakePodcastRepository(), radioApi: api);
      await tester.tap(find.text(_en.librarySectionRadio));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('radio-featured-loading')),
        findsOneWidget,
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('RAC1'), findsOneWidget);
    });
  });

  group('country', () {
    testWidgets('the device region is the default and is named in the app '
        'language', (tester) async {
      await _open(tester, region: 'DE', api: FakeRadioApi(), locale: 'es');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('radio-country')),
          matching: find.text('Alemania'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a stored choice wins over the region', (tester) async {
      final open = await _open(tester, stored: 'JP', region: 'ES');
      expect(open.api.featuredCalls.single.country, 'JP');
      expect(find.text('Japan'), findsOneWidget);
    });

    testWidgets('changing it asks the new country and keeps the choice', (
      tester,
    ) async {
      final api = FakeRadioApi()
        ..featuredBy['PT'] = [stationOf('p1', name: 'Radio Lisboa')];
      final open = await _open(tester, api: api);
      await tester.tap(find.byKey(const ValueKey('radio-country')));
      await tester.pumpAndSettle();
      expect(find.text(_en.radioCountryTitle), findsOneWidget);
      // The current one is marked.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('radio-country-ES')),
        300,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('radio-country-ES')),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('radio-country-search')),
        'port',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('radio-country-PT')), findsOneWidget);
      expect(find.byKey(const ValueKey('radio-country-ES')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('radio-country-PT')));
      await tester.pumpAndSettle();

      expect(open.store.value, 'PT');
      expect(open.api.featuredCalls.last.country, 'PT');
      expect(find.text('Radio Lisboa'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('radio-country')),
          matching: find.text('Portugal'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the picker finds a country whatever the accents', (
      tester,
    ) async {
      await _open(tester, locale: 'es');
      await tester.tap(find.byKey(const ValueKey('radio-country')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('radio-country-search')),
        'ÅLAND',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('radio-country-AX')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('radio-country-search')),
        'turquia',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('radio-country-TR')), findsOneWidget);
    });

    testWidgets('the picker finds a country by its accent-free name and says '
        'when none matches', (tester) async {
      await _open(tester, locale: 'ca');
      await tester.tap(find.byKey(const ValueKey('radio-country')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('radio-country-search')),
        'mexic',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('radio-country-MX')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('radio-country-search')),
        'zzzz',
      );
      await tester.pumpAndSettle();
      expect(find.text('Cap país coincideix.'), findsOneWidget);
    });

    testWidgets('dismissing the picker keeps the country', (tester) async {
      final open = await _open(tester);
      await tester.tap(find.byKey(const ValueKey('radio-country')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(open.store.value, isNull);
      expect(open.api.featuredCalls, hasLength(1));
    });
  });

  group('errors and offline', () {
    testWidgets('radio unavailable: a clear message with Try again, and the '
        'favourites stay', (tester) async {
      final api = FakeRadioApi()
        ..failure = const SearchException(
          SearchErrorKind.unavailable,
          'unexpected HTTP status 503',
        );
      await _open(tester, api: api, favourites: [_fav('a')]);
      expect(tester.takeException(), isNull);
      expect(find.text(_en.radioUnavailable), findsOneWidget);
      expect(find.byKey(const ValueKey('radio-retry')), findsOneWidget);
      expect(_row('favourite-a'), findsOneWidget);

      api
        ..failure = null
        ..featuredBy['ES'] = [stationOf('u1', name: 'Back again')];
      await tester.tap(find.byKey(const ValueKey('radio-retry')));
      await tester.pumpAndSettle();
      expect(find.text(_en.radioUnavailable), findsNothing);
      expect(find.text('Back again'), findsOneWidget);
      expect(api.featuredCalls, hasLength(2));
    });

    testWidgets('a build with no server says radio is unavailable too', (
      tester,
    ) async {
      final api = FakeRadioApi()
        ..failure = const SearchException(
          SearchErrorKind.notConfigured,
          'no server',
        );
      await _open(tester, api: api);
      expect(find.text(_en.radioUnavailable), findsOneWidget);
    });

    testWidgets('offline: says so and still lists the favourites from the '
        'local snapshot', (tester) async {
      final api = FakeRadioApi()
        ..failure = const SearchException(SearchErrorKind.network, 'network');
      await _open(
        tester,
        api: api,
        favourites: [_fav('a'), _fav('b')],
        network: FakeNetworkStatus(NetworkType.none),
      );
      expect(find.text(_en.radioOffline), findsOneWidget);
      expect(find.text(_en.radioUnavailable), findsNothing);
      expect(find.text('Fav a'), findsOneWidget);
      expect(find.text('Fav b'), findsOneWidget);
      expect(find.byKey(const ValueKey('radio-retry')), findsOneWidget);
    });

    testWidgets('pull to refresh asks the featured stations again', (
      tester,
    ) async {
      final api = FakeRadioApi();
      await _open(tester, api: api);
      expect(api.featuredCalls, hasLength(1));
      await tester.fling(
        find.byType(CustomScrollView).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(api.featuredCalls, hasLength(2));
    });
  });
}
