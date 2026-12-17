import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/radio/radio_country_store.dart';
import 'package:blackholecast/data/radio/server_radio_api.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:blackholecast/ui/radio/country_names.dart';
import 'package:blackholecast/ui/shell/search_panel.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_network_status.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/fake_search_service.dart';
import '../../support/pump_app.dart';

final en = lookupAppLocalizations(const Locale('en'));
Finder key(String name) => find.byKey(ValueKey(name));

void main() {
  testWidgets(
    'desktop Radio search can retry a 503 without retyping the query',
    (tester) async {
      var calls = 0;
      final api = ServerRadioApi(
        baseUrl: Uri.parse('https://catalogue.test'),
        userAgent: 'test',
        client: MockClient(
          (_) async => ++calls == 1
              ? http.Response('{"code":"radio_unavailable"}', 503)
              : http.Response('{"stations":[]}', 200),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            radioApiProvider.overrideWithValue(api),
            radioSearchDebounceProvider.overrideWithValue(Duration.zero),
            networkTypeProvider.overrideWith(
              (_) => Stream.value(NetworkType.wifi),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: SearchPanel(
                results: const SearchResults(query: 'needle'),
                items: const [],
                highlight: -1,
                query: 'needle',
                onActivate: (_) {},
                onRetry: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final filter = key('search-filter-radio');
      await tester.ensureVisible(filter);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(find.text(en.radioUnavailable), findsOneWidget);
      final retry = find.widgetWithText(TextButton, en.searchRetry);
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(key('panel-no-results'), findsOneWidget);
    },
  );

  for (final hasPodcast in [false, true]) {
    testWidgets(
      'phone: a stalled radio call times out without hiding podcast content ($hasPodcast)',
      (tester) async {
        var calls = 0;
        final gate = Completer<http.Response>();
        final a = podcastOf('Needle Stories', author: 'A', episodes: []);
        await pumpApp(
          tester,
          FakePodcastRepository([a]),
          tab: ShellTab.search,
          searchService: FakeSearchService(podcasts: hasPodcast ? [a] : []),
          radioApi: ServerRadioApi(
            baseUrl: Uri.parse('https://catalogue.test'),
            userAgent: 'test',
            client: MockClient((_) {
              calls++;
              return gate.future;
            }),
          ),
        );
        await tester.enterText(key('search-field'), 'needle');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 1);
        if (hasPodcast) expect(find.text('Needle Stories'), findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        expect(key('search-skeleton'), findsNothing);
        expect(
          find.text(en.searchNoResultsFor('needle')),
          hasPodcast ? findsNothing : findsOneWidget,
        );
        if (hasPodcast) expect(find.text('Needle Stories'), findsOneWidget);
        await tester.pump(const Duration(minutes: 1));
        expect(calls, 1);
        gate.complete(http.Response('{"stations":[]}', 200));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final failure in [
    'radio_unavailable',
    'radio_upstream_failed',
    'offline',
    'timeout',
  ]) {
    testWidgets(
      'Library: $failure surfaces a retry and retains local favourites',
      (tester) async {
        var calls = 0;
        final blocked = Completer<http.Response>();
        final api = ServerRadioApi(
          baseUrl: Uri.parse('https://catalogue.test'),
          userAgent: 'test',
          timeout: const Duration(seconds: 2),
          client: MockClient((request) async {
            expect(request.url.queryParameters['country'], 'BZ');
            expect(request.url.queryParameters['language'], 'en');
            ++calls;
            if (calls > 1) return http.Response('{"stations":[]}', 200);
            if (failure == 'offline') throw http.ClientException('offline');
            if (failure == 'timeout') return blocked.future;
            return http.Response('{"code":"$failure"}', 503);
          }),
        );
        await pumpApp(
          tester,
          FakePodcastRepository(),
          deviceRegion: 'BZ',
          radioApi: api,
          network: FakeNetworkStatus(
            failure == 'offline' ? NetworkType.none : NetworkType.wifi,
          ),
          radioFavourites: FakeRadioFavouritesRepository(const [
            FavouriteStation(
              id: 'local',
              name: 'Local FM',
              streamUrl: 'https://radio.test/local',
            ),
          ]),
        );
        await tester.tap(find.text(en.librarySectionRadio));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(
          find.text(
            failure == 'offline' ? en.radioOffline : en.radioUnavailable,
          ),
          findsOneWidget,
        );
        expect(find.text('Local FM'), findsOneWidget);
        await tester.pump(const Duration(minutes: 1));
        expect(calls, 1);
        await tester.tap(key('radio-retry'));
        await tester.pumpAndSettle();
        expect(calls, 2);
        expect(
          find.text(en.radioFeaturedEmpty(radioCountryName('BZ', 'en'))),
          findsOneWidget,
        );
        expect(find.text('Local FM'), findsOneWidget);
        blocked.complete(http.Response('{"stations":[]}', 200));
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'country selection persists in the real settings row across providers',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      ProviderContainer build(String region) => ProviderContainer(
        overrides: [
          radioCountryStoreProvider.overrideWithValue(
            SettingsRadioCountryStore(db),
          ),
          deviceRegionProvider.overrideWithValue(region),
        ],
      );
      final first = build('BZ');
      expect(await first.read(radioCountryProvider.future), 'BZ');
      await first.read(radioCountryProvider.notifier).choose('PT');
      first.dispose();
      final second = build('CA');
      addTearDown(second.dispose);
      expect(await second.read(radioCountryProvider.future), 'PT');
      expect((await db.select(db.settings).get()).single.key, 'radio_country');
    },
  );
}
