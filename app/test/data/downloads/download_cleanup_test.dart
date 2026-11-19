import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/downloads/auto_delete_episode_state_repository.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/downloads/played_downloads_sweeper.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:drift/drift.dart' show Value;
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

/// Settings whose reads can wait ([gate]) or be observed ([onRead]).
class _HookedSettings extends FakePlaybackSettingsRepository {
  Future<void>? gate;
  void Function(int read)? onRead;
  var reads = 0;

  @override
  Stream<PlaybackSettings> watch() {
    reads++;
    onRead?.call(reads);
    final g = gate;
    if (g == null) return super.watch();
    return Stream.fromFuture(g).asyncExpand((_) => super.watch());
  }
}

/// A manager whose delete and sweep always fail.
class _BrokenManager implements DownloadManager {
  @override
  Future<void> delete(Uri feedUrl, String guid) async =>
      throw StateError('disk gone');

  @override
  Future<void> deletePodcast(Uri feedUrl) async =>
      throw StateError('disk gone');

  @override
  Future<void> sweepPlayedDownloads() async => throw StateError('disk gone');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late _HookedSettings settings;
  late DriftDownloadManager manager;
  late FakeEpisodePlayer player;
  late DriftEpisodeStateRepository realStates;
  var now = DateTime.utc(2026, 5, 1, 10);

  /// Moves the clock of the manager and of the state repository.
  void at(int minute) => now = DateTime.utc(2026, 5, 1, 10, minute);

  /// Marks played through the wrapper over the real state repository, as the
  /// tracker does.
  Future<void> markPlayed(Uri feed, String guid) =>
      AutoDeleteEpisodeStateRepository(
        realStates,
        manager,
      ).markPlayed(feed, guid);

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
    settings = _HookedSettings();
    now = DateTime.utc(2026, 5, 1, 10);
    player = FakeEpisodePlayer();
    realStates = DriftEpisodeStateRepository(db, clock: () => now);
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
    manager = DriftDownloadManager(
      db,
      downloader,
      settings,
      userAgent: 't',
      clock: () => now,
      player: () => player,
    );
    await manager.start();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('delete after played (S7)', () {
    late FakeEpisodeStateRepository fakeStates;
    late AutoDeleteEpisodeStateRepository repository;

    setUp(() {
      fakeStates = FakeEpisodeStateRepository();
      repository = AutoDeleteEpisodeStateRepository(fakeStates, manager);
    });

    test(
      'marking played deletes that download when the switch is on',
      () async {
        await download(_feed, _ep('g1'));
        await download(_feed, _ep('g2'));
        expect(settings.current.deleteAfterPlayed, isTrue);

        await markPlayed(_feed, 'g1');

        expect(await manager.get(_feed, 'g1'), isNull);
        expect(dir.listSync(), hasLength(1));
        expect(
          (await manager.get(_feed, 'g2'))!.status,
          DownloadStatus.downloaded,
        );
        expect((await realStates.get(_feed, 'g1')).played, isTrue);
      },
    );

    test('the wrapper marks first and only triggers the sweep', () async {
      await download(_feed, _ep('g1'));
      // The wrapped repository does not write to the database here, so the
      // sweep finds nothing played: the file stays.
      await repository.markPlayed(_feed, 'g1');
      expect(fakeStates.markPlayedCalls, [(_feed, 'g1')]);
      expect(manager.sweepRuns, greaterThan(0));
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('the switch off keeps the download', () async {
      await settings.setDeleteAfterPlayed(false);
      await download(_feed, _ep('g1'));
      await markPlayed(_feed, 'g1');
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
      expect(dir.listSync(), hasLength(1));
    });

    test('an episode without a download is just marked played', () async {
      await markPlayed(_feed, 'nope');
      expect((await realStates.get(_feed, 'nope')).played, isTrue);
      expect(downloader.canceled, isEmpty);
    });

    test('a pending download of a played episode is left alone', () async {
      final e = _ep('g1');
      await manager.enqueue(_podcast(_feed, [e]), e);
      await markPlayed(_feed, 'g1');
      expect((await manager.get(_feed, 'g1'))!.status, DownloadStatus.queued);
      expect(downloader.canceled, isEmpty);
    });

    test('a failing sweep does not fail markPlayed', () async {
      final broken = AutoDeleteEpisodeStateRepository(
        fakeStates,
        _BrokenManager(),
      );
      await broken.markPlayed(_feed, 'g1');
      expect(fakeStates.markPlayedCalls, [(_feed, 'g1')]);
    });

    test('a failing markPlayed sweeps nothing', () async {
      await download(_feed, _ep('g1'));
      final runs = manager.sweepRuns;
      final failing = AutoDeleteEpisodeStateRepository(
        _FailingStates(),
        manager,
      );
      await expectLater(failing.markPlayed(_feed, 'g1'), throwsStateError);
      expect(manager.sweepRuns, runs);
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('everything else goes straight to the wrapped repository', () async {
      await repository.savePosition(_feed, 'g1', const Duration(seconds: 9));
      expect(fakeStates.savePositionCalls, [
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

    test('a download requested after marking played is retained', () async {
      at(10);
      await markPlayed(_feed, 'g1');
      at(20);
      await download(_feed, _ep('g1'));
      await manager.sweepPlayedDownloads();
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
      expect(dir.listSync(), hasLength(1));

      // Played again after that download: now it goes.
      at(30);
      await markPlayed(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNull);
    });

    test('a download that completed at the very instant is deleted', () async {
      at(10);
      await download(_feed, _ep('g1'));
      await markPlayed(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNull);
    });

    test('a played mark without a time never deletes', () async {
      await download(_feed, _ep('g1'));
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: _feed.toString(),
              guid: 'g1',
              played: const Value(true),
              updatedAt: now,
              deviceId: 'd',
            ),
          );
      await manager.sweepPlayedDownloads();
      expect(await manager.get(_feed, 'g1'), isNotNull);
    });

    test('the same GUID in another podcast is unaffected', () async {
      await download(_feed, _ep('g1'));
      await download(_other, _ep('g1'));
      await markPlayed(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNull);
      expect(
        (await manager.get(_other, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
      expect(dir.listSync(), hasLength(1));
    });

    test(
      'the same GUID playing in another podcast does not protect it',
      () async {
        await download(_feed, _ep('g1'));
        await player.play(_podcast(_other, [_ep('g1')]), _ep('g1'));
        await markPlayed(_feed, 'g1');
        expect(await manager.get(_feed, 'g1'), isNull);
      },
    );
  });

  group('the episode that is loaded in the player (S7)', () {
    late PlayedDownloadSweeper sweeper;
    final podcast = _podcast(_feed, [_ep('g1'), _ep('g2')]);

    Future<void> settleAll() async {
      for (var i = 0; i < 3; i++) {
        await pumpEventQueue();
        await manager.idle;
      }
    }

    File fileOf(String guid) => File(
      '${dir.path}/'
      '${downloader.requests.lastWhere((r) => r.url.path.endsWith('$guid.mp3')).fileName}',
    );

    setUp(() {
      sweeper = PlayedDownloadSweeper(manager, player, settings);
      addTearDown(sweeper.dispose);
    });

    test('a replay while the sweep waits never unlinks the file', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      at(20);
      // Marked played; the sweep is in progress (its settings read waits).
      await realStates.markPlayed(_feed, 'g1');
      final gate = Completer<void>();
      settings.gate = gate.future;
      final sweep = manager.sweepPlayedDownloads();
      await pumpEventQueue();
      // The user replays the episode, then the sweep goes on.
      await player.play(podcast, podcast.episodes[0]);
      gate.complete();
      await sweep;
      await settleAll();

      expect(file.existsSync(), isTrue, reason: 'it is being played');
      expect(
        (await manager.get(_feed, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('a replay between the checks and the unlink keeps the file', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      at(20);
      await realStates.markPlayed(_feed, 'g1');
      // The replay starts while the sweep removes the row.
      var armed = false;
      final unlinkGuard = player;
      manager.beforeSweepUnlink = () {
        if (armed) return;
        armed = true;
        unawaited(unlinkGuard.play(podcast, podcast.episodes[0]));
      };
      await manager.sweepPlayedDownloads();
      await settleAll();
      expect(file.existsSync(), isTrue);
    });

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
      await markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isTrue);
    });

    test('so is a finished one that is still loaded (any status)', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      player.emit(player.state.copyWith(playing: false, completed: true));
      await markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isTrue);
    });

    test(
      'turning the switch off before the sweep reaches it keeps it',
      () async {
        await download(_feed, _ep('g1'));
        await download(_feed, _ep('g2'));
        at(20);
        await realStates.markPlayed(_feed, 'g1');
        await realStates.markPlayed(_feed, 'g2');
        // Read 1 starts the sweep; read 2 is the recheck of the first episode.
        settings.reads = 0;
        settings.onRead = (read) {
          if (read == 2) settings.setDeleteAfterPlayed(false);
        };
        await manager.sweepPlayedDownloads();
        expect(
          (await manager.get(_feed, 'g1'))!.status,
          DownloadStatus.downloaded,
        );
        expect(
          (await manager.get(_feed, 'g2'))!.status,
          DownloadStatus.downloaded,
        );
        expect(dir.listSync(), hasLength(2));
      },
    );

    test('deletion happens after switching to another episode', () async {
      await download(_feed, _ep('g1'));
      await download(_feed, _ep('g2'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      await markPlayed(_feed, 'g1');
      await settleAll();
      expect(file.existsSync(), isTrue);

      await player.play(podcast, podcast.episodes[1]);
      await settleAll();
      expect(file.existsSync(), isFalse);
      expect(await manager.get(_feed, 'g1'), isNull);
      expect(
        (await manager.get(_feed, 'g2'))!.status,
        DownloadStatus.downloaded,
        reason: 'the episode that plays now is not played, so it stays',
      );
    });

    test('and after the player has nothing loaded any more', () async {
      await download(_feed, _ep('g1'));
      final file = fileOf('g1');
      await player.play(podcast, podcast.episodes[0]);
      await markPlayed(_feed, 'g1');
      player.emit(PlaybackState.idle);
      await settleAll();
      expect(file.existsSync(), isFalse);
    });

    test(
      'playing an episode to its end deletes it once the player moves on',
      () async {
        await download(_feed, _ep('g1'));
        final file = fileOf('g1');
        final tracker = ListeningProgressTracker(
          player,
          AutoDeleteEpisodeStateRepository(realStates, manager),
        );
        addTearDown(tracker.dispose);
        at(20);
        await player.play(podcast, podcast.episodes[0]);
        player.emit(
          player.state.copyWith(position: const Duration(minutes: 5)),
        );
        player.emit(player.state.copyWith(completed: true, playing: false));
        await settleAll();
        expect((await realStates.get(_feed, 'g1')).played, isTrue);
        expect(file.existsSync(), isTrue, reason: 'still the loaded episode');

        player.emit(PlaybackState.idle);
        await settleAll();
        expect(file.existsSync(), isFalse);
      },
    );

    test('switching the setting on sweeps what was kept', () async {
      await settings.setDeleteAfterPlayed(false);
      await download(_feed, _ep('g1'));
      await markPlayed(_feed, 'g1');
      expect(await manager.get(_feed, 'g1'), isNotNull);
      await settings.setDeleteAfterPlayed(true);
      await settleAll();
      expect(await manager.get(_feed, 'g1'), isNull);
    });

    test('switching it off sweeps nothing', () async {
      await download(_feed, _ep('g1'));
      final runs = manager.sweepRuns;
      await settings.setDeleteAfterPlayed(false);
      await settleAll();
      expect(manager.sweepRuns, runs);
    });

    test('after dispose the player does not trigger sweeps', () async {
      await download(_feed, _ep('g1'));
      await player.play(podcast, podcast.episodes[0]);
      await markPlayed(_feed, 'g1');
      await sweeper.dispose();
      await player.play(podcast, podcast.episodes[1]);
      await settleAll();
      expect(fileOf('g1').existsSync(), isTrue);
    });

    test(
      'runs do not overlap and a burst of triggers adds exactly one',
      () async {
        await download(_feed, _ep('g1'));
        final gate = Completer<void>();
        settings.gate = gate.future;
        final runs = manager.sweepRuns;
        final first = manager.sweepPlayedDownloads();
        await pumpEventQueue();
        final more = [
          for (var i = 0; i < 5; i++) manager.sweepPlayedDownloads(),
        ];
        await pumpEventQueue();
        expect(manager.sweepRuns - runs, 1, reason: 'one run is in progress');
        gate.complete();
        await Future.wait([first, ...more]);
        expect(manager.sweepRuns - runs, 2, reason: 'one more for the burst');
      },
    );

    test('a trigger after the runs finished starts a new one', () async {
      final runs = manager.sweepRuns;
      await manager.sweepPlayedDownloads();
      await manager.sweepPlayedDownloads();
      expect(manager.sweepRuns - runs, 2);
    });
  });

  group('start-up sweep (S7)', () {
    test(
      'deletes what was played before it completed... only if played later',
      () async {
        at(10);
        await download(_feed, _ep('g1'));
        await download(_feed, _ep('g2'));
        at(20);
        await realStates.markPlayed(_feed, 'g1');
        // g2 was never played.
        final fresh = DriftDownloadManager(
          db,
          downloader,
          settings,
          userAgent: 't',
          clock: () => now,
          player: () => player,
        );
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(await fresh.get(_feed, 'g1'), isNull);
        expect(
          (await fresh.get(_feed, 'g2'))!.status,
          DownloadStatus.downloaded,
        );
      },
    );

    test('does not delete the episode the player holds', () async {
      await download(_feed, _ep('g1'));
      at(20);
      await realStates.markPlayed(_feed, 'g1');
      await player.play(_podcast(_feed, [_ep('g1')]), _ep('g1'));
      final fresh = DriftDownloadManager(
        db,
        downloader,
        settings,
        userAgent: 't',
        clock: () => now,
        player: () => player,
      );
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(await fresh.get(_feed, 'g1'), isNotNull);
    });

    test('does nothing with the switch off', () async {
      await download(_feed, _ep('g1'));
      at(20);
      await realStates.markPlayed(_feed, 'g1');
      await settings.setDeleteAfterPlayed(false);
      final fresh = DriftDownloadManager(
        db,
        downloader,
        settings,
        userAgent: 't',
        clock: () => now,
      );
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(await fresh.get(_feed, 'g1'), isNotNull);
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
