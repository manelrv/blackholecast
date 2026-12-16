import 'dart:async';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_desktop_window.dart';
import '../../support/fake_network_status.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/fake_recent_searches_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/fake_search_service.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const debounce = Duration(milliseconds: 400);

final field = find.byKey(const ValueKey('search-field'));
final noResults = find.text(l10n.searchNoResultsFor('rac1'));

final alpha = podcastOf('Alpha rac1', author: 'Ana', episodes: []);

FakeRadioApi radioWith({String query = 'rac1', int count = 2}) => FakeRadioApi()
  ..searchBy[query] = [
    for (var i = 0; i < count; i++)
      stationOf('s$i', name: 'Radio $query $i', favicon: null),
  ];

/// The filter chips scroll sideways: Radio is the last one.
Future<void> chooseFilter(WidgetTester tester, String name) async {
  final chip = find.byKey(ValueKey('search-filter-$name'));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

const _failure = SearchException(SearchErrorKind.unavailable, '503');

Future<List<RadioStation>> _open(
  WidgetTester tester, {
  required FakeRadioApi api,
  FakeSearchService? service,
  FakeRadioFavouritesRepository? favourites,
  FakeNetworkStatus? network,
  String text = 'rac1',
}) async {
  final tapped = <RadioStation>[];
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: ShellTab.search,
    radioApi: api,
    radioFavourites: favourites,
    network: network,
    recentSearches: FakeRecentSearchesRepository(),
    searchService: service ?? FakeSearchService(),
    overrides: [stationTapProvider.overrideWithValue(tapped.add)],
  );
  await tester.enterText(field, text);
  await tester.pump(debounce);
  await tester.pumpAndSettle();
  return tapped;
}

void main() {
  group('Search screen', () {
    testWidgets('a Radio group after the podcast groups, with the stations '
        'of the whole catalogue', (tester) async {
      final api = radioWith();
      await _open(
        tester,
        api: api,
        service: FakeSearchService(
          directory: FakeSearchRepository([resultOf('Zeta')]),
          podcasts: [alpha],
        ),
      );
      expect(api.searchCalls, ['rac1']);
      final radio = find.byKey(const ValueKey('search-group-radio'));
      expect(radio, findsOneWidget);
      expect(find.text(l10n.searchGroupRadio), findsWidgets);
      expect(find.text('Radio rac1 0'), findsOneWidget);
      expect(find.text('Radio rac1 1'), findsOneWidget);
      expect(find.text('Spain · Català'), findsNWidgets(2));
      expect(
        tester.getTopLeft(radio).dy,
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('search-group-discover')))
              .dy,
        ),
      );
    });

    testWidgets('All shows Following, Discover new and Radio; Podcasts '
        'shows the first two and no radio (S4.1.2)', (tester) async {
      final api = radioWith();
      await _open(
        tester,
        api: api,
        service: FakeSearchService(
          directory: FakeSearchRepository([resultOf('Zeta')]),
          podcasts: [alpha],
        ),
      );
      Finder group(String g) => find.byKey(ValueKey('search-group-$g'));
      expect(group('podcasts'), findsOneWidget);
      expect(group('discover'), findsOneWidget);
      expect(group('radio'), findsOneWidget);
      await chooseFilter(tester, 'podcasts');
      expect(group('podcasts'), findsOneWidget);
      expect(group('discover'), findsOneWidget);
      expect(group('radio'), findsNothing);
    });

    testWidgets('a tap plays the station and the heart makes it a favourite', (
      tester,
    ) async {
      final favourites = FakeRadioFavouritesRepository();
      final tapped = await _open(
        tester,
        api: radioWith(),
        favourites: favourites,
      );
      await tester.tap(find.byKey(const ValueKey('station-fav-s1')));
      await tester.pumpAndSettle();
      expect([for (final f in favourites.current) f.id], ['s1']);
      await tester.tap(find.text('Radio rac1 0'));
      expect(tapped.single.id, 's0');
    });

    testWidgets('a radio-only match is shown, not "No results"', (
      tester,
    ) async {
      await _open(tester, api: radioWith());
      expect(noResults, findsNothing);
      expect(find.text('Radio rac1 0'), findsOneWidget);
    });

    testWidgets('no station and nothing else: No results, once radio has '
        'settled', (tester) async {
      await _open(tester, api: FakeRadioApi());
      expect(noResults, findsOneWidget);
    });

    testWidgets('while the stations are awaited and nothing else matched, '
        'the skeleton shows, not "No results"', (tester) async {
      final api = radioWith();
      final gate = Completer<void>();
      api.searchGate = gate.future;
      await _open(tester, api: api);
      expect(find.byKey(const ValueKey('search-skeleton')), findsOneWidget);
      expect(noResults, findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Radio rac1 0'), findsOneWidget);
      expect(find.byKey(const ValueKey('search-skeleton')), findsNothing);
    });

    testWidgets('a failing radio is silent under All and the rest shows', (
      tester,
    ) async {
      final api = radioWith()..failure = _failure;
      await _open(
        tester,
        api: api,
        service: FakeSearchService(
          directory: FakeSearchRepository([resultOf('Zeta')]),
          podcasts: [alpha],
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('search-group-radio')), findsNothing);
      expect(
        find.byKey(const ValueKey('search-group-podcasts')),
        findsOneWidget,
      );
      expect(find.text(l10n.radioUnavailable), findsNothing);
    });

    testWidgets('the Radio filter shows only stations; 7 are cut to five '
        'under All and shown whole under Radio', (tester) async {
      final api = radioWith(count: 7);
      await _open(
        tester,
        api: api,
        service: FakeSearchService(
          directory: FakeSearchRepository([resultOf('Zeta')]),
          podcasts: [alpha],
        ),
      );
      expect(find.text('Radio rac1 4'), findsOneWidget);
      expect(find.text('Radio rac1 5'), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('search-see-all-radio')),
      );
      await tester.tap(find.byKey(const ValueKey('search-see-all-radio')));
      await tester.pumpAndSettle();
      expect(find.text('Radio rac1 6'), findsOneWidget);

      await chooseFilter(tester, 'radio');
      expect(find.text('Radio rac1 6'), findsOneWidget);
      expect(find.byKey(const ValueKey('search-group-podcasts')), findsNothing);
      expect(find.byKey(const ValueKey('search-group-discover')), findsNothing);

      await chooseFilter(tester, 'podcasts');
      expect(find.byKey(const ValueKey('search-group-radio')), findsNothing);
    });

    testWidgets('under the Radio filter a failure says so with Try again, '
        'and offline says offline', (tester) async {
      final api = radioWith()..failure = _failure;
      await _open(tester, api: api);
      await chooseFilter(tester, 'radio');
      expect(find.text(l10n.radioUnavailable), findsOneWidget);
      expect(noResults, findsNothing);
      api.failure = null;
      await tester.tap(find.text(l10n.searchRetry));
      await tester.pumpAndSettle();
      expect(find.text('Radio rac1 0'), findsOneWidget);
      expect(api.searchCalls, hasLength(2));
    });

    testWidgets('offline under the Radio filter', (tester) async {
      final api = radioWith()
        ..failure = const SearchException(SearchErrorKind.network, 'x');
      await _open(
        tester,
        api: api,
        network: FakeNetworkStatus(NetworkType.none),
      );
      await chooseFilter(tester, 'radio');
      expect(find.text(l10n.radioOffline), findsOneWidget);
    });

    testWidgets('a pasted link or one character asks the radio nothing', (
      tester,
    ) async {
      final api = radioWith();
      await _open(tester, api: api, text: 'https://example.com/feed.xml');
      expect(api.searchCalls, isEmpty);
      await tester.enterText(field, 'r');
      await tester.pump(debounce);
      await tester.pumpAndSettle();
      expect(api.searchCalls, isEmpty);
    });
  });

  group('desktop panel', () {
    const withBar = PlatformServices(
      nativeAudioEngine: false,
      androidEffects: false,
      backgroundRefresh: false,
      quickActions: false,
      appIntents: false,
      windowControls: false,
      homeWidget: false,
      desktopWindow: true,
      menuBar: false,
      unifiedTitleBar: true,
      onDeviceTranscription: false,
    );
    final panel = find.byKey(const ValueKey('search-panel'));
    final barField = find.byKey(const ValueKey('top-bar-search'));

    Future<List<RadioStation>> pumpPanel(
      WidgetTester tester, {
      required FakeRadioApi api,
      FakeSearchService? service,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 900);
      addTearDown(tester.view.reset);
      final tapped = <RadioStation>[];
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        radioApi: api,
        recentSearches: FakeRecentSearchesRepository(),
        searchService: service ?? FakeSearchService(),
        overrides: [
          platformServicesProvider.overrideWithValue(withBar),
          desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
          stationTapProvider.overrideWithValue(tapped.add),
        ],
      );
      await tester.tap(barField);
      await tester.enterText(barField, 'rac1');
      await tester.pump();
      await tester.pump();
      await tester.pump(debounce);
      await tester.pumpAndSettle();
      return tapped;
    }

    testWidgets('lists the stations in a Radio group; a tap plays one', (
      tester,
    ) async {
      final tapped = await pumpPanel(
        tester,
        api: radioWith(),
        service: FakeSearchService(podcasts: [alpha]),
      );
      expect(panel, findsOneWidget);
      expect(find.byKey(const ValueKey('panel-group-radio')), findsOneWidget);
      expect(find.byKey(const ValueKey('panel-station-s0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('panel-station-s1')));
      expect(tapped.single.id, 's1');
    });

    testWidgets('a radio-only match is not "No results"', (tester) async {
      await pumpPanel(tester, api: radioWith());
      expect(find.byKey(const ValueKey('panel-no-results')), findsNothing);
      expect(find.text('Radio rac1 0'), findsOneWidget);
    });

    testWidgets('no station and nothing else is "No results"', (tester) async {
      await pumpPanel(tester, api: FakeRadioApi());
      expect(find.byKey(const ValueKey('panel-no-results')), findsOneWidget);
    });

    testWidgets('a failing radio is silent under All and says so under the '
        'Radio filter', (tester) async {
      final api = radioWith()..failure = _failure;
      await pumpPanel(tester, api: api);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('panel-radio-error')), findsNothing);
      await chooseFilter(tester, 'radio');
      expect(find.byKey(const ValueKey('panel-radio-error')), findsOneWidget);
      expect(find.text(l10n.radioUnavailable), findsOneWidget);
      expect(find.byKey(const ValueKey('panel-no-results')), findsNothing);
    });
  });
}
