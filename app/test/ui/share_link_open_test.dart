import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/share_link.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/share.dart';
import 'package:blackholecast/state/share_links.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_radio.dart';
import '../support/fake_share.dart';
import '../support/fake_share_api.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _rss =
    '<rss version="2.0"><channel><title>Alpha</title><item><title>Pilot</title>'
    '<guid>g1</guid><enclosure url="https://cdn.example.com/p.mp3" '
    'type="audio/mpeg" length="1"/></item></channel></rss>';

final _feed = Uri.parse('https://example.com/alpha.xml');

SharedItem _episode() => SharedItem(
  kind: SharedKind.episode,
  code: 'k3m9x2abq',
  title: 'Pilot',
  podcastTitle: 'Alpha',
  feedUrl: _feed,
  episodeGuid: 'g1',
);

Podcast _followed() => Podcast(
  feedUrl: _feed,
  title: 'Alpha',
  episodes: [
    Episode(
      guid: 'g1',
      title: 'Pilot',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
    ),
  ],
);

void main() {
  late FakeShareApi shareApi;
  late FakeIncomingShareSource source;
  late FakeEpisodePlayer player;
  late FakeRadioApi radio;
  late List<Uri> fetched;

  setUp(() {
    shareApi = FakeShareApi();
    source = FakeIncomingShareSource();
    player = FakeEpisodePlayer();
    radio = FakeRadioApi();
    fetched = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    List<Podcast> subscriptions = const [],
    String feedBody = _rss,
    int feedStatus = 200,
    bool selectTab = true,
  }) => pumpApp(
    tester,
    FakePodcastRepository(subscriptions),
    selectTab: selectTab,
    player: player,
    radioApi: radio,
    overrides: [
      shareApiProvider.overrideWithValue(shareApi),
      incomingShareSourceProvider.overrideWithValue(source),
      feedFetcherProvider.overrideWithValue(
        FeedFetcher(
          client: MockClient((request) async {
            fetched.add(request.url);
            return http.Response(feedBody, feedStatus);
          }),
          userAgent: 'test',
        ),
      ),
    ],
  );

  Future<void> open(WidgetTester tester, ShareLink link) async {
    source.open(link);
    await tester.pumpAndSettle();
  }

  testWidgets('an episode of a followed podcast opens its detail, without '
      'fetching the feed', (tester) async {
    shareApi.records['k3m9x2abq'] = _episode();
    await pump(tester, subscriptions: [_followed()]);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    expect(find.byType(PodcastPreviewScreen), findsNothing);
    expect(fetched, isEmpty);
    expect(player.playCalls, isEmpty);
  });

  testWidgets('an episode of a podcast that is not followed opens the preview '
      'and then the episode on top of it', (tester) async {
    shareApi.records['k3m9x2abq'] = _episode();
    await pump(tester);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    expect(fetched, isNotEmpty);
    expect(
      find.byType(PodcastPreviewScreen, skipOffstage: false),
      findsOneWidget,
    );
    // Back from the episode lands on the preview, where it can be followed.
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(EpisodeDetailScreen), findsNothing);
    expect(find.byType(PodcastScreen), findsOneWidget);
  });

  testWidgets('t offers to play from that minute and never autoplays', (
    tester,
  ) async {
    shareApi.records['k3m9x2abq'] = _episode();
    await pump(tester, subscriptions: [_followed()]);

    await open(
      tester,
      const ShareLink('k3m9x2abq', startAt: Duration(minutes: 12, seconds: 30)),
    );

    expect(player.playCalls, isEmpty);
    expect(find.text(l10n.incomingSharePlayFrom('12:30')), findsOneWidget);

    await tester.tap(find.text(l10n.incomingSharePlayFrom('12:30')));
    await tester.pumpAndSettle();
    // Not the loaded episode: it plays from there (the same path as the
    // times in the notes).
    expect(player.playCalls, hasLength(1));
    expect(player.playCalls.single.$2.guid, 'g1');
  });

  testWidgets('an episode the feed does not have opens the podcast and says '
      'so', (tester) async {
    shareApi.records['k3m9x2abq'] = SharedItem(
      kind: SharedKind.episode,
      code: 'k3m9x2abq',
      title: 'Gone',
      feedUrl: _feed,
      episodeGuid: 'nope',
    );
    await pump(tester);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(find.byType(EpisodeDetailScreen), findsNothing);
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(find.text(l10n.incomingShareEpisodeMissing), findsOneWidget);
  });

  testWidgets('a podcast that is followed opens its page; one that is not '
      'opens the preview', (tester) async {
    shareApi.records['k3m9x2abq'] = SharedItem(
      kind: SharedKind.podcast,
      code: 'k3m9x2abq',
      title: 'Alpha',
      feedUrl: _feed,
    );
    await pump(tester, subscriptions: [_followed()]);
    await open(tester, const ShareLink('k3m9x2abq'));
    expect(find.byType(PodcastScreen), findsOneWidget);
    expect(find.byType(PodcastPreviewScreen), findsNothing);
  });

  testWidgets('a podcast that is not followed opens the preview', (
    tester,
  ) async {
    shareApi.records['k3m9x2abq'] = SharedItem(
      kind: SharedKind.podcast,
      code: 'k3m9x2abq',
      title: 'Alpha',
      feedUrl: _feed,
    );
    await pump(tester);
    await open(tester, const ShareLink('k3m9x2abq'));
    expect(find.byType(PodcastPreviewScreen), findsOneWidget);
  });

  testWidgets('a radio station plays and shows the player', (tester) async {
    shareApi.records['k3m9x2abq'] = SharedItem(
      kind: SharedKind.radio,
      code: 'k3m9x2abq',
      title: 'Radio Uno',
      stationId: 'curated:uno',
    );
    const station = RadioStation(
      id: 'curated:uno',
      name: 'Radio Uno',
      streamUrl: 'https://stream.example.com/uno',
      curated: true,
    );
    radio.stationsById['curated:uno'] = station;
    await pump(tester);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(player.stationCalls, [station]);
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('a station the server does not know says so', (tester) async {
    shareApi.records['k3m9x2abq'] = SharedItem(
      kind: SharedKind.radio,
      code: 'k3m9x2abq',
      title: 'Radio Uno',
      stationId: 'curated:uno',
    );
    await pump(tester);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(player.stationCalls, isEmpty);
    expect(find.text(l10n.incomingShareNotFound), findsOneWidget);
  });

  testWidgets('an unknown code says the link is not valid and opens nothing', (
    tester,
  ) async {
    await pump(tester);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(find.text(l10n.incomingShareNotFound), findsOneWidget);
    expect(find.byType(EpisodeDetailScreen), findsNothing);
    expect(find.byType(PodcastPreviewScreen), findsNothing);
  });

  testWidgets('offline or a server error says it could not open the link', (
    tester,
  ) async {
    shareApi.failure = const SearchException(SearchErrorKind.network, 'x');
    await pump(tester);

    await open(tester, const ShareLink('k3m9x2abq'));

    expect(find.text(l10n.incomingShareFailed), findsOneWidget);
    expect(find.text(l10n.incomingShareNotFound), findsNothing);
  });

  testWidgets('a link that arrived before the app was ready opens once', (
    tester,
  ) async {
    shareApi.records['k3m9x2abq'] = _episode();
    source.pending.add(const ShareLink('k3m9x2abq'));
    await pump(tester, subscriptions: [_followed()], selectTab: false);
    await tester.pumpAndSettle();

    expect(source.listenCalls, 1);
    expect(shareApi.asked, ['k3m9x2abq']);
    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    expect(source.pending, isEmpty);
  });

  group('desktop shell (wide window)', () {
    Future<void> pumpDesktop(
      WidgetTester tester, {
      List<Podcast> subscriptions = const [],
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 900);
      addTearDown(tester.view.reset);
      await pumpApp(
        tester,
        FakePodcastRepository(subscriptions),
        player: player,
        radioApi: radio,
        overrides: [
          platformServicesProvider.overrideWithValue(
            // A desktop without the native menu bar, which tests cannot host.
            platformServicesFor(TargetPlatform.linux),
          ),
          shareApiProvider.overrideWithValue(shareApi),
          incomingShareSourceProvider.overrideWithValue(source),
          feedFetcherProvider.overrideWithValue(
            FeedFetcher(
              client: MockClient((request) async => http.Response(_rss, 200)),
              userAgent: 'test',
            ),
          ),
        ],
      );
      expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    }

    testWidgets('an episode opens in the shell: the sidebar stays and back '
        'lands on the preview', (tester) async {
      shareApi.records['k3m9x2abq'] = _episode();
      await pumpDesktop(tester);

      await open(tester, const ShareLink('k3m9x2abq'));

      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
      // Both screens are inside the shell's own navigator, none over it.
      final root = tester.state<NavigatorState>(find.byType(Navigator).first);
      expect(root.canPop(), isFalse);
      expect(
        find.byType(PodcastPreviewScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('a followed podcast opens its page in the shell', (
      tester,
    ) async {
      shareApi.records['k3m9x2abq'] = SharedItem(
        kind: SharedKind.podcast,
        code: 'k3m9x2abq',
        title: 'Alpha',
        feedUrl: _feed,
      );
      await pumpDesktop(tester, subscriptions: [_followed()]);

      await open(tester, const ShareLink('k3m9x2abq'));

      expect(find.byType(PodcastScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    });

    testWidgets('a radio station plays and the player opens', (tester) async {
      shareApi.records['k3m9x2abq'] = SharedItem(
        kind: SharedKind.radio,
        code: 'k3m9x2abq',
        title: 'Radio Uno',
        stationId: 'curated:uno',
      );
      const station = RadioStation(
        id: 'curated:uno',
        name: 'Radio Uno',
        streamUrl: 'https://stream.example.com/uno',
        curated: true,
      );
      radio.stationsById['curated:uno'] = station;
      await pumpDesktop(tester);

      await open(tester, const ShareLink('k3m9x2abq'));

      expect(player.stationCalls, [station]);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });
  });

  testWidgets('without a share source nothing happens', (tester) async {
    await pumpApp(tester, FakePodcastRepository());
    await tester.pumpAndSettle();
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });
}
