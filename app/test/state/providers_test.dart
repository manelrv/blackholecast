import 'dart:io';

import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_download_settings.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:fake_async/fake_async.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_cover_cache_manager.dart';
import '../support/fake_downloader.dart';
import '../support/fake_listening_stats_repository.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_queue_repository.dart';

void main() {
  searchProviderTests();
  downloadProviderTests();
  autoDownloadProviderTests();
  test(
    'repository fetches with the app User-Agent and feeds the stream',
    () async {
      final agents = <String?>[];
      final client = MockClient((request) async {
        agents.add(request.headers['User-Agent']);
        return http.Response(
          '<rss version="2.0"><channel><title>T</title></channel></rss>',
          200,
        );
      });
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(client),
          databaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(subscriptionsProvider, (_, _) {});
      await container
          .read(podcastRepositoryProvider)
          .subscribe(Uri.parse('https://a.example.com/f'));
      await pumpEventQueue();

      expect(agents, [userAgent]);
      expect(sub.read().value!.map((p) => p.title), ['T']);
    },
  );

  test('repository providers are backed by the database', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    expect(
      container.read(podcastRepositoryProvider),
      isA<DriftPodcastRepository>(),
    );
    expect(
      container.read(episodeStateRepositoryProvider),
      isA<DriftEpisodeStateRepository>(),
    );
    expect(
      container.read(queueRepositoryProvider),
      isA<DriftQueueRepository>(),
    );
  });

  test('episode tap hook plays the episode on the player', () async {
    final player = FakeEpisodePlayer();
    final container = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        playbackSettingsRepositoryProvider.overrideWithValue(
          FakePlaybackSettingsRepository(),
        ),
        episodeStateRepositoryProvider.overrideWithValue(
          FakeEpisodeStateRepository(),
        ),
        queueRepositoryProvider.overrideWithValue(FakeQueueRepository()),
        downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
      ],
    );
    addTearDown(container.dispose);
    final podcast = Podcast(
      feedUrl: Uri.parse('https://a.example.com/f'),
      title: 'T',
    );
    final episode = Episode(
      guid: 'g',
      title: 'E',
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/e.mp3')),
    );
    container.read(episodeTapProvider)(podcast, episode);
    await pumpEventQueue();

    expect(player.playCalls.single.$1, same(podcast));
    expect(player.playCalls.single.$2, same(episode));
  });

  test('playback state provider starts idle and follows the player', () async {
    final player = FakeEpisodePlayer();
    final container = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        playbackSettingsRepositoryProvider.overrideWithValue(
          FakePlaybackSettingsRepository(),
        ),
        episodeStateRepositoryProvider.overrideWithValue(
          FakeEpisodeStateRepository(),
        ),
        queueRepositoryProvider.overrideWithValue(FakeQueueRepository()),
        downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(playbackStateProvider, (_, _) {});
    await pumpEventQueue();
    expect(sub.read().value!.episode, isNull);

    player.emit(PlaybackState.idle.copyWith(playing: true));
    await pumpEventQueue();
    expect(sub.read().value!.playing, isTrue);
  });

  test('using playback saves the listening position, until disposed', () async {
    final player = FakeEpisodePlayer();
    final states = FakeEpisodeStateRepository();
    final container = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        playbackSettingsRepositoryProvider.overrideWithValue(
          FakePlaybackSettingsRepository(),
        ),
        episodeStateRepositoryProvider.overrideWithValue(states),
        queueRepositoryProvider.overrideWithValue(FakeQueueRepository()),
        downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
      ],
    );
    final feed = Uri.parse('https://a.example.com/f');
    final podcast = Podcast(feedUrl: feed, title: 'T');
    final episode = Episode(
      guid: 'g',
      title: 'E',
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/e.mp3')),
    );
    container.listen(playbackStateProvider, (_, _) {});
    container.read(episodeTapProvider)(podcast, episode);
    await pumpEventQueue();
    await player.seek(const Duration(seconds: 30));
    await pumpEventQueue();
    expect(states.savePositionCalls, [
      (feed, 'g', const Duration(seconds: 30)),
    ]);

    container.dispose();
    await player.seek(const Duration(seconds: 60));
    await pumpEventQueue();
    expect(states.savePositionCalls, hasLength(1));
  });

  test('episode states provider follows the repository', () async {
    final states = FakeEpisodeStateRepository();
    final container = ProviderContainer(
      overrides: [episodeStateRepositoryProvider.overrideWithValue(states)],
    );
    addTearDown(container.dispose);
    final feed = Uri.parse('https://a.example.com/f');
    final sub = container.listen(episodeStatesProvider(feed), (_, _) {});
    await pumpEventQueue();
    expect(sub.read().value, isEmpty);
    await states.markPlayed(feed, 'g');
    await pumpEventQueue();
    expect(sub.read().value!['g']!.played, isTrue);
  });

  group('playback settings', () {
    final feed = Uri.parse('https://a.example.com/f');
    final podcast = Podcast(feedUrl: feed, title: 'T');
    Episode episodeNamed(String guid) => Episode(
      guid: guid,
      title: guid,
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/$guid.mp3')),
    );

    ProviderContainer containerWith(
      FakeEpisodePlayer player,
      FakePlaybackSettingsRepository settings, [
      FakeEpisodeStateRepository? states,
    ]) {
      final container = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          playbackSettingsRepositoryProvider.overrideWithValue(settings),
          episodeStateRepositoryProvider.overrideWithValue(
            states ?? FakeEpisodeStateRepository(),
          ),
          queueRepositoryProvider.overrideWithValue(FakeQueueRepository()),
          downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
          // Playing counts statistics, and a pause writes them.
          listeningStatsRepositoryProvider.overrideWithValue(
            FakeListeningStatsRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('the repository provider is backed by the database', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      expect(
        container.read(playbackSettingsRepositoryProvider),
        isA<DriftPlaybackSettingsRepository>(),
      );
      final sub = container.listen(playbackSettingsProvider, (_, _) {});
      await pumpEventQueue();
      expect(sub.read().value, const PlaybackSettings());
      await container.read(playbackSettingsRepositoryProvider).setSkipBack(60);
      await pumpEventQueue();
      expect(sub.read().value, const PlaybackSettings(skipBack: 60));
    });

    test('the stored default speed applies to every new play', () async {
      final player = FakeEpisodePlayer();
      final container = containerWith(
        player,
        FakePlaybackSettingsRepository(const PlaybackSettings(speed: 1.5)),
      );
      container.listen(playbackStateProvider, (_, _) {});
      await pumpEventQueue();
      expect(player.speedCalls, [1.5]);

      container.read(episodeTapProvider)(podcast, episodeNamed('a'));
      await pumpEventQueue();
      expect(player.state.speed, 1.5);
      container.read(episodeTapProvider)(podcast, episodeNamed('b'));
      await pumpEventQueue();
      expect(player.state.speed, 1.5);
    });

    test(
      'a new default speed applies to the current episode at once',
      () async {
        final player = FakeEpisodePlayer();
        final settings = FakePlaybackSettingsRepository();
        final container = containerWith(player, settings);
        container.listen(playbackStateProvider, (_, _) {});
        container.read(episodeTapProvider)(podcast, episodeNamed('a'));
        await pumpEventQueue();
        expect(player.state.speed, 1.0);

        await settings.setSpeed(2.0);
        await pumpEventQueue();
        expect(player.state.speed, 2.0);
        container.read(episodeTapProvider)(podcast, episodeNamed('b'));
        await pumpEventQueue();
        expect(player.state.speed, 2.0);
      },
    );

    test(
      'settings that do not change the speed leave the player alone',
      () async {
        final player = FakeEpisodePlayer();
        final settings = FakePlaybackSettingsRepository();
        final container = containerWith(player, settings);
        container.listen(playbackStateProvider, (_, _) {});
        await pumpEventQueue();
        final before = player.speedCalls.length;
        await settings.setSkipBack(30);
        await pumpEventQueue();
        expect(player.speedCalls, hasLength(before));
      },
    );

    test('the sleep timer lives with the container and flushes on fire', () {
      fakeAsync((async) {
        final player = FakeEpisodePlayer();
        final states = FakeEpisodeStateRepository();
        final container = containerWith(
          player,
          FakePlaybackSettingsRepository(),
          states,
        );
        final timer = container.read(sleepTimerProvider);
        expect(container.read(sleepTimerProvider), same(timer));

        container.listen(playbackStateProvider, (_, _) {});
        container.read(episodeTapProvider)(podcast, episodeNamed('a'));
        async.flushMicrotasks();
        player.emit(
          player.state.copyWith(position: const Duration(seconds: 3)),
        );
        async.flushMicrotasks();

        final seen = <SleepTimerState>[];
        container.listen(sleepTimerStateProvider, (_, next) {
          if (next.value != null) seen.add(next.value!);
        });
        timer.start(const Duration(minutes: 5));
        async.flushMicrotasks();
        expect(seen.last, const SleepTimerCountdown(Duration(minutes: 5)));

        async.elapse(const Duration(minutes: 5));
        async.flushMicrotasks();
        expect(player.state.playing, isFalse);
        expect(states.savePositionCalls, [
          (feed, 'a', const Duration(seconds: 3)),
        ]);
        expect(seen.last, const SleepTimerOff());
      });
    });

    test('disposing the container cancels a pending sleep timer', () {
      fakeAsync((async) {
        final player = FakeEpisodePlayer();
        final container = ProviderContainer(
          overrides: [
            episodePlayerProvider.overrideWithValue(player),
            playbackSettingsRepositoryProvider.overrideWithValue(
              FakePlaybackSettingsRepository(),
            ),
            episodeStateRepositoryProvider.overrideWithValue(
              FakeEpisodeStateRepository(),
            ),
          ],
        );
        container.read(sleepTimerProvider).start(const Duration(minutes: 5));
        container.dispose();
        async.elapse(const Duration(minutes: 10));
        async.flushMicrotasks();
        expect(player.pauseCalls, 0);
      });
    });
  });

  group('queue', () {
    final podcast = Podcast(
      feedUrl: Uri.parse('https://a.example.com/f'),
      title: 'T',
    );
    Episode episode(String guid) => Episode(
      guid: guid,
      title: guid,
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/$guid.mp3')),
    );
    late FakeEpisodePlayer player;
    late FakeQueueRepository queue;
    late FakePlaybackSettingsRepository settings;
    late ProviderContainer container;

    setUp(() {
      player = FakeEpisodePlayer();
      queue = FakeQueueRepository([(podcast, episode('q1'))]);
      settings = FakePlaybackSettingsRepository();
      container = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          playbackSettingsRepositoryProvider.overrideWithValue(settings),
          episodeStateRepositoryProvider.overrideWithValue(
            FakeEpisodeStateRepository(),
          ),
          queueRepositoryProvider.overrideWithValue(queue),
          downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
        ],
      );
    });
    tearDown(() => container.dispose());

    test('the queue provider follows the repository', () async {
      final sub = container.listen(queueProvider, (_, _) {});
      await pumpEventQueue();
      expect(sub.read().value!.map((e) => e.episode.guid), ['q1']);
      await queue.addLast(podcast, episode('q2'));
      await pumpEventQueue();
      expect(sub.read().value!.map((e) => e.episode.guid), ['q1', 'q2']);
    });

    test('the advancer plays the next episode when one completes', () async {
      final advancer = container.read(queueAdvancerProvider);
      expect(advancer, isA<QueueAdvancer>());
      container.read(episodeTapProvider)(podcast, episode('now'));
      await pumpEventQueue();
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect([for (final (_, e) in player.playCalls) e.guid], ['now', 'q1']);
      expect(queue.current, isEmpty);
    });

    test('showing the playback state also arms the advancer', () async {
      container.listen(playbackStateProvider, (_, _) {});
      await player.play(podcast, episode('now'));
      await pumpEventQueue();
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect(player.state.episode!.guid, 'q1');
    });

    test('the advancer honors the autoplay setting', () async {
      await settings.setAutoplayQueue(false);
      container.read(queueAdvancerProvider);
      await player.play(podcast, episode('now'));
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect([for (final (_, e) in player.playCalls) e.guid], ['now']);
    });

    test('the advancer respects an end-of-episode sleep timer', () async {
      container.read(queueAdvancerProvider);
      await player.play(podcast, episode('now'));
      container.read(sleepTimerProvider).startAtEndOfEpisode();
      player.emit(player.state.copyWith(playing: false, completed: true));
      await pumpEventQueue();
      expect([for (final (_, e) in player.playCalls) e.guid], ['now']);
      expect(queue.current, hasLength(1));
    });

    test('tapping a queued episode plays it and removes it', () async {
      container.read(episodeTapProvider)(podcast, episode('q1'));
      await pumpEventQueue();
      expect(player.playCalls.single.$2.guid, 'q1');
      expect(queue.current, isEmpty);
    });

    test('tapping another episode leaves the queue alone', () async {
      container.read(episodeTapProvider)(podcast, episode('other'));
      await pumpEventQueue();
      expect(player.playCalls.single.$2.guid, 'other');
      expect(queue.current.map((e) => e.episode.guid), ['q1']);
    });

    test(
      'tapping a station plays it live and leaves the queue alone',
      () async {
        const station = RadioStation(
          id: 'uuid-1',
          name: 'Radio Uno',
          streamUrl: 'https://live.test/uno',
        );
        container.read(stationTapProvider)(station);
        await pumpEventQueue();
        expect(player.stationCalls, [station]);
        expect(player.playCalls, isEmpty);
        expect(player.state.station, station);
        expect(queue.current.map((e) => e.episode.guid), ['q1']);

        // It never completes into the queue.
        player.emit(player.state.copyWith(playing: false, completed: true));
        await pumpEventQueue();
        expect(player.playCalls, isEmpty);
        expect(queue.current.map((e) => e.episode.guid), ['q1']);
      },
    );
  });
}

void downloadProviderTests() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late ProviderContainer container;
  final feed = Uri.parse('https://a.example.com/f');
  final episode = Episode(
    guid: 'g1',
    title: 'E',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/g1.mp3')),
  );
  final podcast = Podcast(feedUrl: feed, title: 'P', episodes: [episode]);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('providers_dl');
    downloader = FakeDownloader(dir.path);
    final client = MockClient(
      (request) async => http.Response(
        '<rss version="2.0"><channel><title>P</title><item><title>E</title>'
        '<guid>g1</guid><enclosure url="https://cdn.example.com/g1.mp3" '
        'type="audio/mpeg"/></item></channel></rss>',
        200,
      ),
    );
    container = ProviderContainer(
      overrides: [
        httpClientProvider.overrideWithValue(client),
        databaseProvider.overrideWithValue(db),
        downloaderProvider.overrideWithValue(downloader),
        episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> download() async {
    final manager = container.read(downloadManagerProvider);
    await manager.start();
    await manager.enqueue(podcast, episode);
    await downloader.complete(downloader.requests.single.taskId);
    await (manager as DriftDownloadManager).idle;
  }

  test('the manager is built on the database and the downloader', () async {
    final manager = container.read(downloadManagerProvider);
    expect(manager, isA<DriftDownloadManager>());
    expect(container.read(downloadManagerProvider), same(manager));
    await download();
    expect(await db.select(db.downloads).get(), hasLength(1));
  });

  test('the downloads providers follow the manager', () async {
    final all = container.listen(downloadsProvider, (_, _) {});
    final byPodcast = container.listen(
      podcastDownloadsProvider(feed),
      (_, _) {},
    );
    final bytes = container.listen(downloadedBytesProvider, (_, _) {});
    await download();
    await pumpEventQueue();
    expect(all.read().value!.single.status, DownloadStatus.downloaded);
    expect(byPodcast.read().value!['g1']!.status, DownloadStatus.downloaded);
    expect(bytes.read().value, 1000);
  });

  test('settings carry the mobile data option', () async {
    final repository = container.read(playbackSettingsRepositoryProvider);
    await repository.setAllowMobileData(true);
    final s = container.listen(playbackSettingsProvider, (_, _) {});
    await pumpEventQueue();
    expect(s.read().value!.allowMobileData, isTrue);
  });

  test('marking an episode played keeps its download', () async {
    await download();
    await container.read(episodeStateRepositoryProvider).markPlayed(feed, 'g1');
    expect(
      (await container.read(downloadManagerProvider).get(feed, 'g1'))!.status,
      DownloadStatus.downloaded,
    );
    expect(dir.listSync(), hasLength(1));
  });

  test('unsubscribing deletes the podcast downloads', () async {
    await container.read(podcastRepositoryProvider).subscribe(feed);
    await download();
    await container.read(podcastRepositoryProvider).unsubscribe(feed);
    expect(
      await container.read(downloadManagerProvider).get(feed, 'g1'),
      isNull,
    );
    expect(dir.listSync(), isEmpty);
  });

  test('disposing the container disposes the downloader', () async {
    container.read(downloadManagerProvider);
    container.dispose();
    await pumpEventQueue();
    expect(downloader.disposed, isTrue);
  });
}

void searchProviderTests() {
  test('search repository falls back to iTunes with the app User-Agent when '
      'no server URL is defined', () async {
    final hosts = <String>[];
    final agents = <String?>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      agents.add(request.headers['User-Agent']);
      return http.Response('{"results":[]}', 200);
    });
    final container = ProviderContainer(
      overrides: [httpClientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);

    await container.read(searchRepositoryProvider).search('x');

    expect(searchApiUrl, isEmpty);
    expect(hosts, ['itunes.apple.com']);
    expect(agents, [userAgent]);
  });
}

/// Per-podcast download settings, the auto-downloader and delete-after-
/// listening (S10-S12) wired through the real providers.
void autoDownloadProviderTests() {
  group('auto-downloads', () {
    final feed = Uri.parse('https://a.example.com/feed');

    test('the settings provider is backed by the database', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      final sub = container.listen(
        podcastDownloadSettingsProvider(feed),
        (_, _) {},
      );
      await pumpEventQueue();
      expect(sub.read().value, const PodcastDownloadSettings());
      await container
          .read(podcastDownloadSettingsRepositoryProvider)
          .setAutoDownload(feed, true);
      await pumpEventQueue();
      expect(
        sub.read().value,
        const PodcastDownloadSettings(autoDownload: true),
      );
    });

    test('a foreground refresh that found a new episode enqueues it '
        'automatically (Wi-Fi only) through the real providers', () async {
      var xml = '<rss version="2.0"><channel><title>T</title></channel></rss>';
      final client = MockClient(
        (request) async => http.Response(
          xml,
          200,
          headers: {'content-type': 'application/rss+xml'},
        ),
      );
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final downloads = FakeDownloadManager();
      final container = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(client),
          databaseProvider.overrideWithValue(db),
          downloadManagerProvider.overrideWithValue(downloads),
          episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
          coverCacheManagerProvider.overrideWithValue(FakeCoverCacheManager()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(podcastRepositoryProvider).subscribe(feed);
      await container
          .read(podcastDownloadSettingsRepositoryProvider)
          .setAutoDownload(feed, true);
      final now = DateTime.now().toUtc();
      xml =
          '<rss version="2.0"><channel><title>T</title><item><title>E</title>'
          '<guid>new</guid><pubDate>${HttpDate.format(now)}</pubDate>'
          '<enclosure url="https://cdn.example.com/e.mp3" type="audio/mpeg"/>'
          '</item></channel></rss>';
      // Later than the moment auto-download was turned on.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await container.read(feedRefreshControllerProvider).refreshAll();
      await pumpEventQueue();
      await container.read(autoDownloaderProvider).run();
      expect(downloads.autoEnqueueCalls, [(feed, 'new')]);
      expect((await downloads.get(feed, 'new'))!.wifiOnly, isTrue);
    });

    test('the delete-after-listening service is built from the shared '
        'state repository', () async {
      final states = FakeEpisodeStateRepository();
      final downloads = FakeDownloadManager([
        EpisodeDownload(
          feedUrl: feed,
          guid: 'g',
          status: DownloadStatus.downloaded,
          createdAt: DateTime.utc(2026, 5, 1),
        ),
      ]);
      final container = ProviderContainer(
        overrides: [
          episodeStateRepositoryProvider.overrideWithValue(states),
          episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
          downloadManagerProvider.overrideWithValue(downloads),
          playbackSettingsRepositoryProvider.overrideWithValue(
            FakePlaybackSettingsRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final service = container.read(deleteAfterListeningProvider);
      await states.markPlayed(feed, 'g');
      await pumpEventQueue();
      await service.idle;
      expect(await downloads.get(feed, 'g'), isNull);
    });
  });
}
