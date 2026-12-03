import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discovery.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/discovery/person_screen.dart';
import 'package:blackholecast/ui/discovery/person_widgets.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/episode_menu_expect.dart';
import '../support/fake_discover.dart';
import '../support/fake_discovery_repository.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

/// Discovery T3: the podcast screen's people and recommendations, the episode
/// detail's people and highlight, and the person page.
AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

final _alphaFeed = Uri.parse('https://example.com/alpha.xml');
final _betaFeed = Uri.parse('https://example.com/beta.xml');

Episode _episode(String guid, {DateTime? at}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  duration: const Duration(hours: 1),
  publishedAt: at ?? DateTime.utc(2026, 11, 24),
);

final _alpha = Podcast(
  feedUrl: _alphaFeed,
  title: 'Alpha',
  episodes: [
    _episode('Pilot'),
    _episode('Two', at: DateTime.utc(2026, 11, 10)),
  ],
);
final _beta = Podcast(
  feedUrl: _betaFeed,
  title: 'Beta',
  episodes: [_episode('Beta one')],
);

const _marta = Person(name: 'Marta Ibáñez');
const _joan = Person(name: 'Joan Ferrer', role: 'guest');
const _lucia = Person(name: 'Lucía Cano', role: 'co-host');

FeedFetcher _fetcher() => FeedFetcher(
  client: MockClient(
    (_) async => http.Response(
      '<rss version="2.0"><channel><title>Gamma</title></channel></rss>',
      200,
    ),
  ),
  userAgent: 'test',
);

Future<void> _openPodcast(
  WidgetTester tester,
  FakeDiscoveryRepository discovery, {
  String locale = 'en',
  List<Podcast>? podcasts,
  FakeEpisodePlayer? player,
  FakeEpisodeStateRepository? states,
  FakeDiscoverApi? directory,
  FakePodcastRepository? repository,
}) async {
  await pumpApp(
    tester,
    repository ?? FakePodcastRepository(podcasts ?? [_alpha, _beta]),
    discovery: discovery,
    discover: DiscoverRepository(
      api: directory ?? FakeDiscoverApi(),
      cache: MemoryDiscoverCache(),
    ),
    locale: locale,
    player: player,
    episodeStates: states,
    overrides: [feedFetcherProvider.overrideWithValue(_fetcher())],
  );
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
}

Future<void> _openDetail(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
  await tester.pumpAndSettle();
}

Future<void> _openPodcastPerson(
  WidgetTester tester,
  Person person,
  FakeDiscoverApi directory,
  FakePodcastRepository podcasts,
) async {
  final discovery = FakeDiscoveryRepository()
    ..podcastPeople[_alphaFeed] = [person]
    ..match = (_) => const PersonMatch(byLink: false, appearances: []);
  await _openPodcast(
    tester,
    discovery,
    directory: directory,
    repository: podcasts,
  );
  await tester.tap(find.byKey(ValueKey('person-${person.name}')));
  await tester.pumpAndSettle();
}

void main() {
  final en = l('en');

  group('podcast screen: people', () {
    testWidgets('lists the people with a role label and initials', (
      tester,
    ) async {
      final discovery = FakeDiscoveryRepository()
        ..podcastPeople[_alphaFeed] = [_marta, _joan, _lucia];
      await _openPodcast(tester, discovery);

      expect(find.text(en.discoveryPeopleTitle), findsOneWidget);
      expect(find.text(en.discoveryPeopleSubtitle), findsOneWidget);
      for (final name in ['Marta Ibáñez', 'Joan Ferrer', 'Lucía Cano']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text(en.personRoleHost), findsOneWidget);
      expect(find.text(en.personRoleGuest), findsOneWidget);
      expect(find.text(en.personRoleCoHost), findsOneWidget);
      // No image: the initials of the name, in a circle.
      expect(find.text('MI'), findsOneWidget);
      expect(find.text('JF'), findsOneWidget);
      final avatar = find.byKey(const ValueKey('person-avatar-Marta Ibáñez'));
      expect(
        tester.widget<ClipOval>(
          find.descendant(of: avatar, matching: find.byType(ClipOval)),
        ),
        isNotNull,
      );
    });

    for (final (locale, host, guest, cohost) in [
      ('es', 'Presenta', 'Invitado/a', 'Copresenta'),
      ('ca', 'Presenta', 'Convidat/ada', 'Copresenta'),
    ]) {
      testWidgets('role labels in $locale', (tester) async {
        final discovery = FakeDiscoveryRepository()
          ..podcastPeople[_alphaFeed] = [_marta, _joan, _lucia];
        await _openPodcast(tester, discovery, locale: locale);
        expect(find.text(host), findsOneWidget);
        expect(find.text(guest), findsOneWidget);
        expect(find.text(cohost), findsOneWidget);
        expect(find.text(l(locale).discoveryPeopleTitle), findsOneWidget);
      });
    }

    testWidgets('an unknown role shows as the feed wrote it', (tester) async {
      final discovery = FakeDiscoveryRepository()
        ..podcastPeople[_alphaFeed] = [
          const Person(name: 'Raúl Moya', role: 'sound designer'),
        ];
      await _openPodcast(tester, discovery);
      expect(find.text('Sound designer'), findsOneWidget);
    });

    testWidgets('nothing shows without people or recommendations', (
      tester,
    ) async {
      await _openPodcast(tester, FakeDiscoveryRepository());
      expect(find.text(en.discoveryPeopleTitle), findsNothing);
      expect(find.text(en.discoveryPodrollTitle), findsNothing);
    });

    testWidgets('a person opens the person page', (tester) async {
      final discovery = FakeDiscoveryRepository()
        ..podcastPeople[_alphaFeed] = [_marta];
      await _openPodcast(tester, discovery);
      await tester.tap(find.byKey(const ValueKey('person-Marta Ibáñez')));
      await tester.pumpAndSettle();
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(discovery.lookups, [_marta]);
    });
  });

  group('podcast screen: recommended by this podcast', () {
    testWidgets('lists the items that have a feed url, skips GUID-only and '
        'non podcast ones', (tester) async {
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [
          PodrollItem(
            feedGuid: 'g1',
            feedUrl: Uri.parse('https://example.com/gamma.xml'),
            title: 'Gamma',
          ),
          const PodrollItem(feedGuid: 'g2', title: 'Only a guid'),
          PodrollItem(
            feedUrl: Uri.parse('https://example.com/music.xml'),
            title: 'A music feed',
            medium: 'music',
          ),
          PodrollItem(feedUrl: Uri.parse('https://example.com/delta.xml')),
        ];
      await _openPodcast(tester, discovery);

      expect(find.text(en.discoveryPodrollTitle), findsOneWidget);
      expect(find.text(en.discoveryPodrollSubtitle), findsOneWidget);
      expect(find.text('Gamma'), findsOneWidget);
      expect(find.text('Only a guid'), findsNothing);
      expect(find.text('A music feed'), findsNothing);
      // Without a title from the feed or the directory it is not shown.
      expect(find.byKey(const ValueKey('podroll-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('podroll-3')), findsNothing);
      expect(find.byKey(const ValueKey('podroll-1')), findsNothing);
    });

    testWidgets('an item with a GUID and no title shows what the directory '
        'says; one the directory does not know and the feed does not name '
        'is hidden', (tester) async {
      final directory = FakeDiscoverApi()
        ..guids['g1'] = DiscoverPodcast(
          feedUrl: Uri.parse('https://podnews.net/rss'),
          title: 'Podnews',
          podcastGuid: 'g1',
        );
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [
          PodrollItem(
            feedGuid: 'g1',
            feedUrl: Uri.parse('https://podnews.net/rss'),
          ),
          PodrollItem(
            feedGuid: 'g2',
            feedUrl: Uri.parse('https://podnews.net/sitemap/trailers.xml'),
          ),
        ];
      await _openPodcast(tester, discovery, directory: directory);
      expect(find.text('Podnews'), findsOneWidget);
      expect(find.byKey(const ValueKey('podroll-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('podroll-1')), findsNothing);
    });

    testWidgets('the subtitle of a row is the directory author, never the '
        'feed host', (tester) async {
      final directory = FakeDiscoverApi()
        ..guids['g1'] = DiscoverPodcast(
          feedUrl: Uri.parse('https://podnews.net/rss'),
          title: 'Podnews',
          author: 'James Cridland',
          podcastGuid: 'g1',
        )
        ..guids['g3'] = DiscoverPodcast(
          feedUrl: Uri.parse('https://noauthor.example.org/rss'),
          title: 'No author',
          podcastGuid: 'g3',
        );
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [
          PodrollItem(
            feedGuid: 'g1',
            feedUrl: Uri.parse('https://podnews.net/rss'),
          ),
          PodrollItem(
            feedGuid: 'g3',
            feedUrl: Uri.parse('https://noauthor.example.org/rss'),
          ),
          PodrollItem(
            feedUrl: Uri.parse('https://example.com/gamma.xml'),
            title: 'Gamma',
          ),
        ];
      await _openPodcast(tester, discovery, directory: directory);

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('podroll-0')),
          matching: find.text('James Cridland'),
        ),
        findsOneWidget,
      );
      expect(find.text('podnews.net'), findsNothing);
      expect(find.text('noauthor.example.org'), findsNothing);
      expect(find.text('example.com'), findsNothing);
      expect(find.text('No author'), findsOneWidget);
      expect(find.text('Gamma'), findsOneWidget);
    });

    testWidgets('hidden when no item has a feed url', (tester) async {
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [const PodrollItem(feedGuid: 'g2', title: 'X')];
      await _openPodcast(tester, discovery);
      expect(find.text(en.discoveryPodrollTitle), findsNothing);
    });

    testWidgets('a GUID-only item is resolved through the directory and '
        'shows with its title; an unknown or unreachable one does not', (
      tester,
    ) async {
      final directory = FakeDiscoverApi()
        ..guids['g2'] = discoverPodcastOf('Resolved', guid: 'g2');
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [
          const PodrollItem(feedGuid: 'g2', title: 'Only a guid'),
          const PodrollItem(feedGuid: 'nobody'),
        ];
      await _openPodcast(tester, discovery, directory: directory);

      expect(find.text(en.discoveryPodrollTitle), findsOneWidget);
      expect(find.text('Resolved'), findsOneWidget);
      expect(find.byKey(const ValueKey('podroll-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('podroll-1')), findsNothing);
      expect(directory.guidCalls, ['g2', 'nobody']);
    });

    testWidgets('a GUID-only item stays hidden while the directory cannot '
        'be reached', (tester) async {
      final directory = FakeDiscoverApi()
        ..failure = const SearchException(SearchErrorKind.network, 'down');
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [const PodrollItem(feedGuid: 'g2')];
      await _openPodcast(tester, discovery, directory: directory);
      expect(find.text(en.discoveryPodrollTitle), findsNothing);
    });

    testWidgets('a podcast that is not followed opens its preview, which '
        'subscribes', (tester) async {
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [
          PodrollItem(
            feedUrl: Uri.parse('https://example.com/gamma.xml'),
            title: 'Gamma',
          ),
        ];
      await _openPodcast(tester, discovery);
      await tester.tap(find.byKey(const ValueKey('podroll-0')));
      await tester.pumpAndSettle();
      expect(find.byType(PodcastPreviewScreen), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, en.subscribeButton),
        findsOneWidget,
      );
    });

    testWidgets('a podcast that is followed says so and opens its screen', (
      tester,
    ) async {
      final discovery = FakeDiscoveryRepository()
        ..podroll[_alphaFeed] = [
          PodrollItem(feedUrl: Uri.parse('HTTPS://EXAMPLE.com/beta.xml')),
        ];
      await _openPodcast(tester, discovery);
      expect(find.text(en.discoveryFollowing), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('podroll-0')));
      await tester.pumpAndSettle();
      expect(find.byType(PodcastPreviewScreen), findsNothing);
      expect(
        find.descendant(
          of: find.byType(PodcastScreen),
          matching: find.text('Beta'),
        ),
        findsWidgets,
      );
    });
  });

  group('episode detail', () {
    const bite = Soundbite(
      start: Duration(minutes: 12, seconds: 40),
      duration: Duration(seconds: 52),
      title: 'A map drawn with a ruler',
    );
    final pilot = (_alphaFeed, 'Pilot');

    testWidgets('shows the people of the episode and its highlight', (
      tester,
    ) async {
      final discovery = FakeDiscoveryRepository()
        ..episodePeople[pilot] = [_marta, _joan]
        ..soundbites[pilot] = [
          bite,
          const Soundbite(
            start: Duration(seconds: 5),
            duration: Duration(seconds: 20),
          ),
        ];
      await _openPodcast(tester, discovery);
      await _openDetail(tester);

      expect(find.text(en.discoveryInThisEpisode), findsOneWidget);
      expect(find.text('Joan Ferrer'), findsOneWidget);
      expect(find.text(en.discoveryClipTitle), findsOneWidget);
      expect(find.text('A map drawn with a ruler'), findsOneWidget);
      expect(find.text(en.discoveryClipMeta('0:52', '12:40')), findsOneWidget);
      // A clip without a title is named after its episode.
      expect(find.text('Pilot'), findsWidgets);
      expect(find.text('Episode highlight'), findsNothing);
      expect(find.text(en.discoveryClipMeta('0:20', '0:05')), findsOneWidget);
    });

    testWidgets('both blocks are hidden when the episode has neither', (
      tester,
    ) async {
      await _openPodcast(tester, FakeDiscoveryRepository());
      await _openDetail(tester);
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
      expect(find.text(en.discoveryInThisEpisode), findsNothing);
      expect(find.text(en.discoveryClipTitle), findsNothing);
    });

    testWidgets('play starts the episode at the start of the clip and pauses '
        'when its length has played', (tester) async {
      final discovery = FakeDiscoveryRepository()..soundbites[pilot] = [bite];
      final player = FakeEpisodePlayer();
      final states = FakeEpisodeStateRepository();
      await _openPodcast(tester, discovery, player: player, states: states);
      await _openDetail(tester);

      final play = find.byKey(const ValueKey('soundbite-play-0'));
      expect(
        find.descendant(
          of: play,
          matching: find.byTooltip(en.discoveryClipPlay),
        ),
        findsOneWidget,
      );
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(player.playCalls.single.$2.guid, 'Pilot');
      // A clip is a preview: the saved position is not touched.
      expect(states.savePositionCalls, isEmpty);
      expect(player.seekCalls.last, const Duration(minutes: 12, seconds: 40));
      expect(find.byTooltip(en.discoveryClipPause), findsOneWidget);

      player.emit(player.state.copyWith(position: const Duration(minutes: 13)));
      await tester.pump();
      expect(player.pauseCalls, 0);
      player.emit(
        player.state.copyWith(
          position: const Duration(minutes: 13, seconds: 33),
        ),
      );
      await tester.pumpAndSettle();
      expect(player.pauseCalls, 1);
      expect(find.byTooltip(en.discoveryClipPlay), findsOneWidget);
    });

    testWidgets('pause on the playing clip pauses the player', (tester) async {
      final discovery = FakeDiscoveryRepository()..soundbites[pilot] = [bite];
      final player = FakeEpisodePlayer();
      await _openPodcast(tester, discovery, player: player);
      await _openDetail(tester);
      await tester.tap(find.byKey(const ValueKey('soundbite-play-0')));
      await tester.pumpAndSettle();
      player.emit(
        player.state.copyWith(
          position: const Duration(minutes: 12, seconds: 41),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('soundbite-play-0')));
      await tester.pumpAndSettle();
      expect(player.pauseCalls, 1);
    });
  });

  group('person page', () {
    final match = PersonMatch(
      byLink: true,
      appearances: [
        PersonAppearance(feedUrl: _alphaFeed, role: 'host'),
        PersonAppearance(feedUrl: _alphaFeed, guid: 'Pilot', role: 'host'),
        PersonAppearance(feedUrl: _alphaFeed, guid: 'Two', role: 'guest'),
        PersonAppearance(feedUrl: _betaFeed, guid: 'Beta one', role: 'co-host'),
        // Not stored on this device: skipped.
        PersonAppearance(
          feedUrl: Uri.parse('https://gone.example.com/feed'),
          role: 'host',
        ),
      ],
    );

    Future<FakeDiscoveryRepository> open(
      WidgetTester tester, {
      required PersonMatch found,
      Person person = _marta,
      String locale = 'en',
    }) async {
      final discovery = FakeDiscoveryRepository()
        ..podcastPeople[_alphaFeed] = [person]
        ..match = (_) => found;
      await _openPodcast(tester, discovery, locale: locale);
      await tester.tap(find.byKey(ValueKey('person-${person.name}')));
      await tester.pumpAndSettle();
      return discovery;
    }

    testWidgets('matched by link: header, note, podcasts and episodes, newest '
        'first', (tester) async {
      await open(tester, found: match);
      expect(find.byType(PersonScreen), findsOneWidget);
      final page = find.byType(PersonScreen);
      Finder inPage(Finder f) => find.descendant(of: page, matching: f);

      expect(inPage(find.text('Marta Ibáñez')), findsOneWidget);
      expect(inPage(find.text('MI')), findsOneWidget);
      // Roles seen, and in how many podcasts.
      expect(
        inPage(
          find.text(
            '${en.personRoleHost}, ${en.personRoleGuest}, '
            '${en.personRoleCoHost} · ${en.personPodcastsCount(2)}',
          ),
        ),
        findsOneWidget,
      );
      expect(inPage(find.text(en.personMatchedByLink)), findsOneWidget);
      expect(inPage(find.text(en.personMatchedByNameTitle)), findsNothing);

      expect(inPage(find.text(en.personPodcastsTitle)), findsOneWidget);
      expect(
        inPage(find.byKey(ValueKey('person-podcast-$_alphaFeed'))),
        findsOneWidget,
      );
      expect(
        inPage(find.byKey(ValueKey('person-podcast-$_betaFeed'))),
        findsOneWidget,
      );
      expect(find.textContaining('gone.example.com'), findsNothing);

      expect(inPage(find.text(en.personEpisodesTitle)), findsOneWidget);
      expect(inPage(find.text(en.personEpisodesSubtitle)), findsOneWidget);
      final order = [
        for (final guid in ['Pilot', 'Beta one', 'Two'])
          tester
              .getTopLeft(inPage(find.byKey(ValueKey('person-episode-$guid'))))
              .dy,
      ];
      // Pilot and Beta one are of the same day; Two is the oldest.
      expect(order[2], greaterThan(order[0]));
      expect(order[2], greaterThan(order[1]));
    });

    group('more from this person', () {
      testWidgets('the directory podcasts that credit the name, not the '
          'followed ones, each with Follow; the match note stays', (
        tester,
      ) async {
        final directory = FakeDiscoverApi()
          ..people['Joan Ferrer'] = [
            discoverPodcastOf('Otro show'),
            DiscoverPodcast(feedUrl: _alphaFeed, title: 'Alpha'),
          ];
        final podcasts = FakePodcastRepository([_alpha, _beta]);
        await _openPodcastPerson(tester, _joan, directory, podcasts);

        expect(find.text(en.discoverPersonMoreTitle), findsOneWidget);
        expect(find.text(en.discoverPersonMoreSubtitle), findsOneWidget);
        expect(find.text('Otro show'), findsOneWidget);
        expect(find.byKey(ValueKey('person-more-$_alphaFeed')), findsNothing);
        expect(directory.personCalls, ['Joan Ferrer']);
        // By name: the warning is still there.
        expect(find.text(en.personMatchedByNameBody), findsOneWidget);

        await tester.ensureVisible(find.text('Otro show'));
        await tester.tap(find.widgetWithText(OutlinedButton, en.searchFollow));
        await tester.pumpAndSettle();
        expect(
          podcasts.subscribeCalls.single.feedUrl,
          Uri.parse('https://feeds.example.com/otro show.xml'),
        );
        expect(find.text(en.searchFollowing), findsOneWidget);
      });

      testWidgets('nothing shows when the directory has nobody else or '
          'cannot be reached', (tester) async {
        final directory = FakeDiscoverApi()
          ..failure = const SearchException(SearchErrorKind.network, 'down');
        await _openPodcastPerson(
          tester,
          _joan,
          directory,
          FakePodcastRepository([_alpha, _beta]),
        );
        expect(find.byKey(const ValueKey('person-more')), findsNothing);
        expect(find.byKey(const ValueKey('person-screen')), findsOneWidget);
      });
    });

    testWidgets('matched by name only: the visible warning, never the link '
        'note', (tester) async {
      await open(
        tester,
        person: _joan,
        found: const PersonMatch(byLink: false, appearances: []),
      );
      expect(find.text('By name only; it may be someone else'), findsOneWidget);
      expect(find.text(en.personMatchedByNameBody), findsOneWidget);
      expect(find.text(en.personMatchedByLink), findsNothing);
    });

    testWidgets('the warning in Spanish, word for word', (tester) async {
      await open(
        tester,
        person: _joan,
        found: const PersonMatch(byLink: false, appearances: []),
        locale: 'es',
      );
      expect(
        find.text('Según el nombre; puede ser otra persona'),
        findsOneWidget,
      );
    });

    testWidgets('a podcast row opens the podcast, an episode row its '
        'detail', (tester) async {
      await open(tester, found: match);
      await tester.tap(find.byKey(ValueKey('person-podcast-$_betaFeed')));
      await tester.pumpAndSettle();
      expect(find.byType(PodcastScreen), findsWidgets);
      expect(find.byType(PersonScreen), findsNothing);
    });

    testWidgets('an episode row opens the episode detail', (tester) async {
      await open(tester, found: match);
      await tester.tap(find.byKey(const ValueKey('person-episode-Pilot')));
      await tester.pumpAndSettle();
      expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    });

    testWidgets('an episode row opens the episode actions', (tester) async {
      await open(tester, found: match);
      await expectEpisodeActions(
        tester,
        find.byKey(const ValueKey('person-episode-Pilot')),
      );
    });

    testWidgets('on a wide window the page stays in the main panel', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);
      await open(tester, found: match);
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('sidebar-nav-library')), findsOneWidget);
    });
  });

  test('a person without an image gets the initials of the first and last '
      'word', () {
    expect(personInitials('Marta Ibáñez'), 'MI');
    expect(personInitials('  ada  '), 'A');
    expect(personInitials('Ludwig van Beethoven'), 'LB');
    expect(personInitials('!!'), '?');
  });
}
