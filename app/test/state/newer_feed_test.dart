import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/state/newer_feed.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_folder_repository.dart';
import '../support/fake_podcast_download_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_search_repository.dart';

/// Finding the newer feed and switching to it (S1, S3, S4 of
/// `odd/tasks/abandoned-feed-notice.md`).
void main() {
  final now = DateTime.utc(2026, 12, 13, 10);
  final oldFeed = Uri.parse('https://old.example.com/feed.xml');
  final newFeed = Uri.parse('https://new.example.com/feed.xml');
  final otherFeed = Uri.parse('https://other.example.com/feed.xml');

  String rss(String? newest) =>
      '''<?xml version="1.0"?><rss version="2.0"><channel><title>Tambor</title>
${newest == null ? '' : '<item><title>Newest</title><guid>n</guid><pubDate>$newest</pubDate>'
                '<enclosure url="https://x.test/a.mp3" type="audio/mpeg" length="1"/></item>'}
</channel></rss>''';

  group('findNewerFeed (S1)', () {
    late List<Uri> fetched;

    FeedFetcher fetcher(Map<String, String?> newestByHost) {
      fetched = [];
      return FeedFetcher(
        userAgent: 'test',
        client: MockClient((request) async {
          fetched.add(request.url);
          if (!newestByHost.containsKey(request.url.host)) {
            return http.Response('', 500);
          }
          return http.Response(rss(newestByHost[request.url.host]), 200);
        }),
      );
    }

    SearchResult result(
      Uri feedUrl, {
      String title = 'Memorias de un tambor',
      String? author = 'Ana',
      List<Uri> alternates = const [],
    }) => SearchResult(
      feedUrl: feedUrl,
      title: title,
      author: author,
      source: SearchSource.server,
      alternateFeedUrls: alternates,
    );

    Future<NewerFeed?> find(
      FakeSearchRepository search,
      FeedFetcher feeds, {
      Uri? feedUrl,
      DateTime? newest,
      String? author = 'Ana',
    }) => findNewerFeed(
      search: search,
      fetcher: feeds,
      feedUrl: feedUrl ?? oldFeed,
      title: 'Memorias de un tambor',
      author: author,
      newest: newest ?? DateTime.utc(2022, 5, 1),
      now: now,
    );

    test('an abandoned feed gets the same show\'s feed with recent '
        'episodes', () async {
      final search = FakeSearchRepository([result(newFeed)]);
      final found = await find(
        search,
        fetcher({'new.example.com': 'Fri, 04 Dec 2026 10:00:00 GMT'}),
      );
      expect(search.queries, ['Memorias de un tambor']);
      expect(found?.feedUrl, newFeed);
      expect(found?.newest, DateTime.utc(2026, 12, 4, 10));
    });

    test('a feed with episodes in the last 6 months asks nothing', () async {
      final search = FakeSearchRepository([result(newFeed)]);
      final found = await find(
        search,
        fetcher({'new.example.com': 'Fri, 04 Dec 2026 10:00:00 GMT'}),
        newest: DateTime.utc(2026, 7, 1),
      );
      expect(found, isNull);
      expect(search.queries, isEmpty);
      expect(fetched, isEmpty);
    });

    test('an iVoox feed asks nothing (it has its own notice, D44)', () async {
      final search = FakeSearchRepository([result(newFeed)]);
      final found = await find(
        search,
        fetcher({'new.example.com': 'Fri, 04 Dec 2026 10:00:00 GMT'}),
        feedUrl: Uri.parse(
          'https://feeds.ivoox.com/feed_fg_f1169241_filtro_1.xml',
        ),
      );
      expect(found, isNull);
      expect(search.queries, isEmpty);
    });

    test('results of another show are not fetched', () async {
      final search = FakeSearchRepository([
        result(newFeed, author: 'Luis'),
        result(otherFeed, title: 'Memorias'),
      ]);
      final found = await find(search, fetcher({}));
      expect(found, isNull);
      expect(fetched, isEmpty);
    });

    test('the followed feed itself is not a candidate', () async {
      final search = FakeSearchRepository([
        result(Uri.parse('https://OLD.example.com/feed.xml')),
      ]);
      final found = await find(search, fetcher({}));
      expect(found, isNull);
      expect(fetched, isEmpty);
    });

    test('a candidate that is abandoned too is not offered', () async {
      final search = FakeSearchRepository([result(newFeed)]);
      final found = await find(
        search,
        fetcher({'new.example.com': 'Mon, 01 Jan 2024 10:00:00 GMT'}),
      );
      expect(found, isNull);
    });

    test(
      'the newest of the candidates wins; failing ones are skipped',
      () async {
        final failing = Uri.parse('https://down.example.com/feed.xml');
        final search = FakeSearchRepository([
          result(failing, alternates: [newFeed]),
          result(otherFeed, author: null),
        ]);
        final found = await find(
          search,
          fetcher({
            'new.example.com': 'Fri, 04 Dec 2026 10:00:00 GMT',
            'other.example.com': 'Sat, 05 Dec 2026 10:00:00 GMT',
          }),
        );
        expect(found?.feedUrl, otherFeed);
        expect(fetched.toSet(), {failing, newFeed, otherFeed});
      },
    );

    test('a failed search shows nothing', () async {
      final search = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'down');
      expect(await find(search, fetcher({})), isNull);
    });
  });

  group('FeedSwitcher (S4)', () {
    Episode episode(String guid, {String? audio}) => Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(
        url: Uri.parse(audio ?? 'https://cdn.example.com/$guid.mp3'),
      ),
    );

    final old = Podcast(
      feedUrl: oldFeed,
      title: 'Tambor',
      episodes: [
        episode('played'),
        episode('started'),
        episode('untouched'),
        episode('moved', audio: 'https://cdn.example.com/moved.mp3'),
        episode('already'),
        episode('gone'),
      ],
    );
    final fresh = Podcast(
      feedUrl: newFeed,
      title: 'Tambor',
      episodes: [
        episode('played'),
        episode('started'),
        episode('untouched'),
        episode('new-id', audio: 'https://cdn.example.com/moved.mp3'),
        episode('already'),
        episode('brand-new'),
      ],
    );
    final playedAt = DateTime.utc(2022, 1, 2);
    const folderId = '6f1d3c1e-8f0a-4c4b-9a55-1b2c3d4e5f60';

    late FakePodcastRepository podcasts;
    late FakeEpisodeStateRepository states;
    late FakePodcastPlaybackSettingsRepository playback;
    late FakePodcastDownloadSettingsRepository downloads;
    late FakeFolderRepository folders;

    FeedSwitcher switcher() => FeedSwitcher(
      podcasts: podcasts,
      states: states,
      playback: playback,
      downloads: downloads,
      folders: folders,
    );

    setUp(() async {
      podcasts = FakePodcastRepository([old])..result = fresh;
      states = FakeEpisodeStateRepository({
        (oldFeed, 'played'): EpisodeState(played: true, playedAt: playedAt),
        (oldFeed, 'started'): const EpisodeState(
          position: Duration(minutes: 12),
        ),
        (oldFeed, 'moved'): EpisodeState(played: true, playedAt: playedAt),
        (oldFeed, 'already'): EpisodeState(played: true, playedAt: playedAt),
        (oldFeed, 'gone'): EpisodeState(played: true, playedAt: playedAt),
        (newFeed, 'already'): const EpisodeState(
          position: Duration(minutes: 3),
        ),
      });
      playback = FakePodcastPlaybackSettingsRepository();
      await playback.setSpeed(oldFeed, 1.5);
      await playback.setSkipIntro(oldFeed, 30);
      await playback.setEpisodeSort(oldFeed, EpisodeSort.oldest);
      downloads = FakePodcastDownloadSettingsRepository();
      await downloads.setAutoDownload(oldFeed, true);
      folders = FakeFolderRepository(
        folders: [
          const Folder(
            id: folderId,
            name: 'Historia',
            colour: SmartListColour.sky,
            icon: FolderIcon.folder,
            position: 0,
          ),
        ],
        memberships: {oldFeed.toString(): folderId},
      );
      playback.speedCalls.clear();
      playback.skipIntroCalls.clear();
      playback.episodeSortCalls.clear();
      downloads.autoDownloadCalls.clear();
    });

    test('follows the new feed and copies progress and played state of '
        'matched episodes that have none there', () async {
      final followed = await switcher().switchTo(old, newFeed);
      expect(followed.feedUrl, newFeed);
      expect(podcasts.subscribeCalls.map((c) => c.feedUrl), [newFeed]);
      final now = await states.watchPodcast(newFeed).first;
      expect(now['played'], EpisodeState(played: true, playedAt: playedAt));
      expect(
        now['started'],
        const EpisodeState(position: Duration(minutes: 12)),
      );
      expect(now['new-id'], EpisodeState(played: true, playedAt: playedAt));
      expect(
        now['already'],
        const EpisodeState(position: Duration(minutes: 3)),
        reason: 'state already on the new feed is never overwritten',
      );
      expect(now.containsKey('untouched'), isFalse);
      expect(now.containsKey('brand-new'), isFalse);
      expect(states.restoreCalls.map((c) => c.$2).toSet(), {
        'played',
        'started',
        'new-id',
      });
    });

    test('copies the podcast settings, order, auto-download and folder; '
        'the old feed is left as it is', () async {
      await switcher().switchTo(old, newFeed);
      final settings = await playback.watch(newFeed).first;
      expect(settings.speed, 1.5);
      expect(settings.skipIntroSeconds, 30);
      expect(settings.episodeSort, EpisodeSort.oldest);
      expect(playback.skipOutroCalls, isEmpty, reason: 'defaults not written');
      expect((await downloads.watch(newFeed).first).autoDownload, isTrue);
      expect(downloads.keepLimitCalls, isEmpty);
      expect(folders.memberships[newFeed.toString()], folderId);
      expect(folders.memberships[oldFeed.toString()], folderId);
      expect(podcasts.unsubscribeCalls, isEmpty);
      expect(
        (await states.watchPodcast(oldFeed).first)['played'],
        EpisodeState(played: true, playedAt: playedAt),
      );
      for (final call in [
        ...playback.speedCalls.map((c) => c.$1),
        ...downloads.autoDownloadCalls.map((c) => c.$1),
        ...states.restoreCalls.map((c) => c.$1),
      ]) {
        expect(call, newFeed);
      }
    });

    test(
      'does not overwrite an explicitly reset destination episode',
      () async {
        const reset = EpisodeState();
        states.seed(newFeed, 'played', reset);
        await switcher().switchTo(old, newFeed);
        expect(await states.get(newFeed, 'played'), reset);
        expect((await states.get(oldFeed, 'played')).played, isTrue);
      },
    );

    test(
      'a folder that no longer exists is skipped, the rest is kept',
      () async {
        folders = FakeFolderRepository(
          memberships: {
            oldFeed.toString(): '00000000-0000-4000-8000-000000000000',
          },
        );
        final followed = await switcher().switchTo(old, newFeed);
        expect(followed.feedUrl, newFeed);
        expect(folders.memberships.containsKey(newFeed.toString()), isFalse);
        expect((await playback.watch(newFeed).first).speed, 1.5);
      },
    );

    test('the same feed as the old one throws before following', () async {
      await expectLater(
        switcher().switchTo(old, Uri.parse('https://OLD.example.com/feed.xml')),
        throwsArgumentError,
      );
      expect(podcasts.subscribeCalls, isEmpty);
      expect(states.restoreCalls, isEmpty);
    });

    test('a failed follow writes nothing', () async {
      podcasts.error = const FeedFetchException(
        FeedFetchErrorKind.network,
        'down',
      );
      await expectLater(
        switcher().switchTo(old, newFeed),
        throwsA(isA<FeedFetchException>()),
      );
      expect(states.restoreCalls, isEmpty);
      expect(playback.speedCalls, isEmpty);
      expect(downloads.autoDownloadCalls, isEmpty);
      expect(folders.memberships.containsKey(newFeed.toString()), isFalse);
    });
  });
}
