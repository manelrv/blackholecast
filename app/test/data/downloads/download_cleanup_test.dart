import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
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
  late FakeEpisodePlayer player;
  final now = DateTime.utc(2026, 5, 1, 10);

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
    player = FakeEpisodePlayer();
    for (final feed in [_feed]) {
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: feed.toString(),
              title: 'P',
              type: 'episodic',
              addedAt: now,
              updatedAt: now,
              deviceId: 'd',
            ),
          );
    }
    manager = DriftDownloadManager(db, downloader, settings, userAgent: 't');
    await manager.start();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('played episodes keep their downloads', () {
    test('marking played, completion included, deletes nothing', () async {
      final states = DriftEpisodeStateRepository(db);
      await download(_feed, _ep('g1'));
      await download(_feed, _ep('g2'));
      await states.markPlayed(_feed, 'g1');
      final tracker = ListeningProgressTracker(player, states);
      addTearDown(tracker.dispose);
      final podcast = _podcast(_feed, [_ep('g1'), _ep('g2')]);
      await player.play(podcast, podcast.episodes[1]);
      player.emit(player.state.copyWith(position: const Duration(minutes: 5)));
      player.emit(player.state.copyWith(completed: true, playing: false));
      await pumpEventQueue();
      player.emit(PlaybackState.idle);
      await pumpEventQueue();
      await manager.idle;

      expect((await states.get(_feed, 'g1')).played, isTrue);
      expect((await states.get(_feed, 'g2')).played, isTrue);
      for (final guid in ['g1', 'g2']) {
        expect(
          (await manager.get(_feed, guid))!.status,
          DownloadStatus.downloaded,
        );
      }
      expect(dir.listSync(), hasLength(2));
      expect(downloader.canceled, isEmpty);
    });

    test('a restart keeps them too', () async {
      await download(_feed, _ep('g1'));
      await DriftEpisodeStateRepository(db).markPlayed(_feed, 'g1');
      final fresh = DriftDownloadManager(
        db,
        downloader,
        settings,
        userAgent: 't',
      );
      addTearDown(fresh.dispose);
      await fresh.start();
      expect((await fresh.get(_feed, 'g1'))!.status, DownloadStatus.downloaded);
    });

    test('they are deleted by hand, one by one or all', () async {
      await download(_feed, _ep('g1'));
      await download(_feed, _ep('g2'));
      await download(_feed, _ep('g3'));
      await manager.delete(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNull);
      await manager.deleteAll();
      expect(await manager.watchAll().first, isEmpty);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('a request from a pre-refresh screen keeps its episode playable', () {
    late DriftPodcastRepository podcasts;
    var feedBody = '';

    String xml(List<String> guids) =>
        '<?xml version="1.0"?><rss version="2.0"><channel><title>T</title>'
        '${[for (final g in guids) '<item><title>Ep $g</title><guid>$g</guid>'
              '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/></item>'].join()}'
        '</channel></rss>';

    setUp(() {
      podcasts = DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient(
            (_) async => http.Response(
              feedBody,
              200,
              headers: {'content-type': 'application/rss+xml'},
            ),
          ),
          userAgent: 't',
        ),
        downloads: manager,
      );
    });

    Future<List<String>> episodeGuids() async => [
      for (final e
          in (await podcasts.watchSubscriptions().first).single.episodes)
        e.guid,
    ];

    test('the episode row is persisted with the request', () async {
      feedBody = xml(['g1', 'g2']);
      final snapshot = await podcasts.subscribe(_feed);
      final screenEpisode = snapshot.episodes.firstWhere((e) => e.guid == 'g1');
      // A refresh drops g1 while the screen still shows the old snapshot.
      feedBody = xml(['g2']);
      await podcasts.subscribe(_feed);
      expect(await episodeGuids(), ['g2']);

      await manager.enqueue(snapshot, screenEpisode);
      final stored = await (db.select(
        db.episodes,
      )..where((e) => e.guid.equals('g1'))).getSingle();
      expect(stored.title, 'Ep g1');
      expect(stored.enclosureUrl, 'https://cdn.example.com/g1.mp3');
      expect(await episodeGuids(), contains('g1'));
      expect(await episodeGuids(), contains('g2'));

      await downloader.complete(downloader.requests.single.taskId);
      await manager.idle;
      // The next refresh keeps it: the download has a playable row.
      await podcasts.subscribe(_feed);
      expect(await episodeGuids(), containsAll(['g1', 'g2']));
      expect(
        await manager.localPath(_feed, 'g1'),
        isNotNull,
        reason: 'the file plays',
      );
    });

    test(
      'a refresh between the request and the completion keeps it too',
      () async {
        feedBody = xml(['g1']);
        final snapshot = await podcasts.subscribe(_feed);
        feedBody = xml(['g2']);
        await podcasts.subscribe(_feed);
        await manager.enqueue(snapshot, snapshot.episodes.single);
        feedBody = xml(['g3']);
        await podcasts.subscribe(_feed);
        await downloader.complete(downloader.requests.single.taskId);
        await manager.idle;
        feedBody = xml(['g3']);
        await podcasts.subscribe(_feed);
        expect(await episodeGuids(), containsAll(['g1', 'g3']));
      },
    );

    test('an open subscription sees the restored episode', () async {
      feedBody = xml(['g1', 'g2']);
      final snapshot = await podcasts.subscribe(_feed);
      final screenEpisode = snapshot.episodes.firstWhere((e) => e.guid == 'g1');
      final seen = <List<String>>[];
      final sub = podcasts.watchSubscriptions().listen(
        (list) => seen.add([for (final e in list.single.episodes) e.guid]),
      );
      addTearDown(sub.cancel);
      await pumpEventQueue();
      feedBody = xml(['g2']);
      await podcasts.subscribe(_feed);
      await pumpEventQueue();
      expect(seen.last, ['g2']);

      await manager.enqueue(snapshot, screenEpisode);
      await pumpEventQueue();
      expect(seen.last, containsAll(['g1', 'g2']));
    });

    test('an episode row that exists is left as it is', () async {
      feedBody = xml(['g1']);
      final snapshot = await podcasts.subscribe(_feed);
      final before = await db.select(db.episodes).get();
      await manager.enqueue(snapshot, snapshot.episodes.single);
      expect(await db.select(db.episodes).get(), before);
    });

    test('the episode row and the download row are written together', () async {
      feedBody = xml(['g1']);
      final snapshot = await podcasts.subscribe(_feed);
      feedBody = xml(['g2']);
      await podcasts.subscribe(_feed);
      await db.customStatement(
        'CREATE TEMP TRIGGER fail_download BEFORE INSERT ON downloads '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(
        manager.enqueue(snapshot, snapshot.episodes.single),
        throwsA(anything),
      );
      expect(await episodeGuids(), ['g2'], reason: 'nothing was left behind');
      expect(downloader.requests, isEmpty);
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
