import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/downloads/auto_delete_episode_state_repository.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feed = Uri.parse('https://a.example.com/feed');
final _other = Uri.parse('https://b.example.com/feed');

Episode _ep(String guid) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
);

Podcast _podcast(Uri feed, List<Episode> episodes) =>
    Podcast(feedUrl: feed, title: 'P', episodes: episodes);

/// A manager whose delete always fails.
class _BrokenManager implements DownloadManager {
  @override
  Future<void> delete(Uri feedUrl, String guid) async =>
      throw StateError('disk gone');

  @override
  Future<void> deletePodcast(Uri feedUrl) async =>
      throw StateError('disk gone');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late FakePlaybackSettingsRepository settings;
  late DriftDownloadManager manager;

  Future<void> download(Uri feed, Episode e, {int bytes = 10}) async {
    await manager.enqueue(_podcast(feed, [e]), e);
    final id = downloader.requests.lastWhere((r) => r.url == e.enclosure.url);
    await downloader.complete(id.taskId, bytes: bytes);
    await manager.idle;
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('cleanup_test');
    downloader = FakeDownloader(dir.path);
    settings = FakePlaybackSettingsRepository();
    manager = DriftDownloadManager(db, downloader, settings, userAgent: 't');
    await manager.start();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('delete after played (S7)', () {
    late FakeEpisodeStateRepository states;
    late AutoDeleteEpisodeStateRepository repository;

    setUp(() {
      states = FakeEpisodeStateRepository();
      repository = AutoDeleteEpisodeStateRepository(states, manager, settings);
    });

    test(
      'marking played deletes that download when the switch is on',
      () async {
        await download(_feed, _ep('g1'));
        await download(_feed, _ep('g2'));
        expect(settings.current.deleteAfterPlayed, isTrue);

        await repository.markPlayed(_feed, 'g1');

        expect(states.markPlayedCalls, [(_feed, 'g1')]);
        expect((await repository.get(_feed, 'g1')).played, isTrue);
        expect(await manager.get(_feed, 'g1'), isNull);
        expect(dir.listSync(), hasLength(1));
        expect(
          (await manager.get(_feed, 'g2'))!.status,
          DownloadStatus.downloaded,
        );
      },
    );

    test('the switch off keeps the download', () async {
      await settings.setDeleteAfterPlayed(false);
      await download(_feed, _ep('g1'));
      await repository.markPlayed(_feed, 'g1');
      expect(states.markPlayedCalls, hasLength(1));
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
      expect(dir.listSync(), hasLength(1));
    });

    test('an episode without a download is just marked played', () async {
      await repository.markPlayed(_feed, 'nope');
      expect(states.markPlayedCalls, [(_feed, 'nope')]);
      expect(downloader.canceled, isEmpty);
    });

    test('a pending download is cancelled too', () async {
      final e = _ep('g1');
      await manager.enqueue(_podcast(_feed, [e]), e);
      await repository.markPlayed(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNull);
      expect(downloader.canceled, hasLength(1));
    });

    test('a failing delete does not fail markPlayed', () async {
      final broken = AutoDeleteEpisodeStateRepository(
        states,
        _BrokenManager(),
        settings,
      );
      await broken.markPlayed(_feed, 'g1');
      expect(states.markPlayedCalls, [(_feed, 'g1')]);
    });

    test('a failing markPlayed deletes nothing', () async {
      await download(_feed, _ep('g1'));
      final failing = AutoDeleteEpisodeStateRepository(
        _FailingStates(),
        manager,
        settings,
      );
      await expectLater(failing.markPlayed(_feed, 'g1'), throwsStateError);
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('everything else goes straight to the wrapped repository', () async {
      await repository.savePosition(_feed, 'g1', const Duration(seconds: 9));
      expect(states.savePositionCalls, [
        (_feed, 'g1', const Duration(seconds: 9)),
      ]);
      expect(
        (await repository.get(_feed, 'g1')).position,
        const Duration(seconds: 9),
      );
      expect(
        (await repository.watchPodcast(_feed).first)['g1']!.position,
        const Duration(seconds: 9),
      );
    });

    test('playing an episode to its end deletes its download', () async {
      await download(_feed, _ep('g1'));
      final player = FakeEpisodePlayer();
      final tracker = ListeningProgressTracker(player, repository);
      addTearDown(tracker.dispose);
      final podcast = _podcast(_feed, [_ep('g1')]);
      await player.play(podcast, podcast.episodes.single);
      player.emit(player.state.copyWith(position: const Duration(minutes: 5)));
      player.emit(player.state.copyWith(completed: true, playing: false));
      await pumpEventQueue();
      await manager.idle;
      await pumpEventQueue();
      await manager.idle;

      expect(states.markPlayedCalls, [(_feed, 'g1')]);
      expect(await manager.get(_feed, 'g1'), isNull);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('the episode that is loaded in the player (S7)', () {
    late FakeEpisodeStateRepository states;
    late FakeEpisodePlayer player;
    late AutoDeleteEpisodeStateRepository repository;
    final podcast = _podcast(_feed, [_ep('g1'), _ep('g2')]);

    Future<void> settleAll() async {
      await pumpEventQueue();
      await manager.idle;
      await pumpEventQueue();
      await manager.idle;
    }

    File fileOf(String guid) {
      final name = downloader.requests
          .lastWhere((r) => r.url.path.endsWith('$guid.mp3'))
          .fileName;
      return File('${dir.path}/$name');
    }

    setUp(() {
      states = FakeEpisodeStateRepository();
      player = FakeEpisodePlayer();
      repository = AutoDeleteEpisodeStateRepository(
        states,
        manager,
        settings,
        player: () => player,
      );
      addTearDown(repository.dispose);
    });

    test(
      'a delayed completion write while it is replayed keeps its file',
      () async {
        await download(_feed, _ep('g1'));
        final file = fileOf('g1');
        // Completed; the write is slow; meanwhile the user replays it.
        await player.play(podcast, podcast.episodes[0]);
        await repository.markPlayed(_feed, 'g1');
        await settleAll();

        expect(file.existsSync(), isTrue, reason: 'it is being played');
        expect(
          (await manager.get(_feed, 'g1'))!.status,
          DownloadStatus.downloaded,
        );
      },
    );

    test('a loading episode is protected too', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: podcast.episodes[0],
          playing: true,
          loading: true,
          loadId: 2,
        ),
      );
      await repository.markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isTrue);
    });

    test('the deferred deletion happens when another episode starts', () async {
      await download(_feed, _ep('g1'));
      await download(_feed, _ep('g2'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      await repository.markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isTrue);

      await player.play(podcast, podcast.episodes[1]);
      await settleAll();
      expect(file.existsSync(), isFalse);
      expect(await manager.get(_feed, 'g1'), isNull);
      expect(
        (await manager.get(_feed, 'g2'))!.status,
        DownloadStatus.downloaded,
        reason: 'the episode that plays now is not touched',
      );
    });

    test(
      'it also happens when the player has nothing loaded any more',
      () async {
        await download(_feed, _ep('g1'));
        final file = fileOf('g1');
        await player.play(podcast, podcast.episodes[0]);
        await repository.markPlayed(_feed, 'g1');
        player.emit(PlaybackState.idle);
        await settleAll();
        expect(file.existsSync(), isFalse);
      },
    );

    test('and when it finished and nothing replays it', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      await repository.markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isTrue);
      player.emit(player.state.copyWith(playing: false, completed: true));
      await settleAll();
      expect(file.existsSync(), isFalse);
    });

    test(
      'a finished episode that is still loaded is deleted at once',
      () async {
        await download(_feed, _ep('g1'));
        final file = fileOf('g1');
        await player.play(podcast, podcast.episodes[0]);
        player.emit(player.state.copyWith(playing: false, completed: true));
        await repository.markPlayed(_feed, 'g1');
        await settleAll();
        expect(file.existsSync(), isFalse);
      },
    );

    test(
      'a deferred deletion is dropped when it is no longer wanted',
      () async {
        await download(_feed, _ep('g1'));
        final file = fileOf('g1');
        await player.play(podcast, podcast.episodes[0]);
        await repository.markPlayed(_feed, 'g1');
        await settings.setDeleteAfterPlayed(false);
        await pumpEventQueue();
        await player.play(podcast, podcast.episodes[1]);
        await settleAll();
        expect(file.existsSync(), isTrue);
      },
    );

    test(
      'the same GUID in another podcast does not protect the file',
      () async {
        await download(_feed, _ep('g1'));
        final file = fileOf('g1');
        await player.play(_podcast(_other, [_ep('g1')]), _ep('g1'));
        await repository.markPlayed(_feed, 'g1');
        await settleAll();
        expect(file.existsSync(), isFalse);
      },
    );

    test('another episode playing does not delay the deletion', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[1]);
      await repository.markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isFalse);
    });

    test('marking twice defers once and still deletes once', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      await repository.markPlayed(_feed, 'g1');
      await repository.markPlayed(_feed, 'g1');
      await player.play(podcast, podcast.episodes[1]);
      await settleAll();
      expect(file.existsSync(), isFalse);
      expect(downloader.canceled, isEmpty);
    });

    test('after dispose nothing is deleted any more', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      await repository.markPlayed(_feed, 'g1');
      await repository.dispose();
      await player.play(podcast, podcast.episodes[1]);
      await settleAll();
      expect(file.existsSync(), isTrue);
    });

    test('without a player it deletes at once, as before', () async {
      final plain = AutoDeleteEpisodeStateRepository(states, manager, settings);
      await download(_feed, _ep('g1'));
      await plain.markPlayed(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNull);
    });
  });

  group('unsubscribing (S7)', () {
    late DriftPodcastRepository podcasts;

    Future<void> subscribe(Uri feed) async {
      await podcasts.subscribe(feed);
    }

    setUp(() {
      final client = MockClient(
        (request) async => http.Response(
          '<?xml version="1.0"?><rss version="2.0"><channel><title>T</title>'
          '<item><title>One</title><guid>g1</guid>'
          '<enclosure url="https://cdn.example.com/g1.mp3" type="audio/mpeg"/>'
          '</item></channel></rss>',
          200,
          headers: {'content-type': 'application/rss+xml'},
        ),
      );
      podcasts = DriftPodcastRepository(
        db,
        FeedFetcher(client: client, userAgent: 't'),
        downloads: manager,
      );
    });

    test(
      'deletes that podcast downloads, files included, and no others',
      () async {
        await subscribe(_feed);
        await subscribe(_other);
        await download(_feed, _ep('g1'));
        await download(_feed, _ep('g2'));
        await download(_other, _ep('h1'));
        final pending = _ep('g3');
        await manager.enqueue(_podcast(_feed, [pending]), pending);

        await podcasts.unsubscribe(Uri.parse('https://A.example.com:443/feed'));

        expect((await manager.watchAll().first).map((d) => d.feedUrl), [
          _other,
        ]);
        expect(dir.listSync(), hasLength(1));
        expect(downloader.canceled, hasLength(1));
        expect(await podcasts.watchSubscriptions().first, hasLength(1));
      },
    );

    test('unsubscribing an unknown feed deletes nothing', () async {
      await subscribe(_feed);
      await download(_feed, _ep('g1'));
      await podcasts.unsubscribe(Uri.parse('https://zzz.example.com/x'));
      expect(await manager.watchAll().first, hasLength(1));
    });

    test('a failing cleanup does not undo the unsubscribe', () async {
      final broken = DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient((_) async => http.Response('', 404)),
          userAgent: 't',
        ),
        downloads: _BrokenManager(),
      );
      await subscribe(_feed);
      await broken.unsubscribe(_feed);
      expect(await podcasts.watchSubscriptions().first, isEmpty);
    });
  });
}

class _FailingStates extends FakeEpisodeStateRepository {
  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async =>
      throw StateError('db down');
}
