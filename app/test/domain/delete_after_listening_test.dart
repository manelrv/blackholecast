import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/delete_after_listening.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_downloader.dart';
import '../support/fake_episode_player.dart';
import '../support/pump_app.dart';

/// The service over the real stack: the drift state repository (played
/// events), the drift settings, the real download manager over a fake engine
/// and a player that pins in that manager, like the real one.
final alpha = podcastOf('Alpha');
final bravo = podcastOf('Bravo');
final heard = episodeOf('Heard');
final other = episodeOf('Other');

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late DriftPlaybackSettingsRepository settings;
  late DriftEpisodeStateRepository states;
  late _Manager manager;
  late FakeEpisodePlayer player;
  late DeleteAfterListening service;

  Future<void> settle() async {
    await pumpEventQueue();
    await service.idle;
    await manager.idle;
    await pumpEventQueue();
  }

  Future<String> download(
    Podcast podcast,
    Episode episode, {
    bool auto = false,
    bool complete = true,
  }) async {
    await manager.enqueue(podcast, episode, auto: auto);
    final request = downloader.requests.last;
    if (complete) await downloader.complete(request.taskId);
    await manager.idle;
    return request.fileName;
  }

  Future<EpisodeDownload?> get(Podcast p, Episode e) =>
      manager.get(p.feedUrl, e.guid);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('after_listening_test');
    downloader = FakeDownloader(dir.path);
    settings = DriftPlaybackSettingsRepository(db);
    states = DriftEpisodeStateRepository(db);
    manager = _Manager(db, downloader, settings);
    for (final p in [alpha, bravo]) {
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: p.feedUrl.toString(),
              title: p.title,
              type: 'episodic',
              addedAt: DateTime.utc(2026, 5, 1),
              updatedAt: DateTime.utc(2026, 5, 1),
              deviceId: 'dev',
            ),
          );
    }
    await manager.start();
    player = FakeEpisodePlayer(files: manager);
    service = DeleteAfterListening(states: states, downloads: manager);
  });
  tearDown(() async {
    await service.dispose();
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  test('an episode marked played with nothing loaded loses its download and '
      'its file, and only that one', () async {
    final name = await download(alpha, heard);
    await download(alpha, other);
    await download(bravo, heard);
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNull);
    expect(File('${dir.path}/$name').existsSync(), isFalse);
    expect(await get(alpha, other), isNotNull);
    expect(await get(bravo, heard), isNotNull);
  });

  test('automatic downloads are deleted too', () async {
    await download(alpha, other, auto: true);
    await states.markPlayed(alpha.feedUrl, 'Other');
    await settle();
    expect(await get(alpha, other), isNull);
  });

  test('every download state is deleted (a queued one too)', () async {
    await download(alpha, heard, complete: false);
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNull);
  });

  test('an episode without a download is a no-op', () async {
    await states.markPlayed(alpha.feedUrl, 'Never downloaded');
    await settle();
    expect(downloader.requests, isEmpty);
  });

  test('another episode loaded in the player does not hold it', () async {
    await download(alpha, heard);
    await player.play(alpha, other);
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNull);
  });

  test('the same GUID of another podcast loaded does not hold it', () async {
    await download(alpha, heard);
    await player.play(bravo, heard);
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNull);
  });

  group('the episode is still loaded in the player', () {
    test(
      'the manager holds the deletion until another episode loads',
      () async {
        await download(alpha, heard);
        await player.play(alpha, heard);
        await states.markPlayed(alpha.feedUrl, 'Heard');
        await settle();
        expect(await get(alpha, heard), isNotNull);

        // Loading the same episode again keeps it held.
        await player.play(alpha, heard);
        await settle();
        expect(await get(alpha, heard), isNotNull);

        await player.play(alpha, other);
        await settle();
        expect(await get(alpha, heard), isNull);
      },
    );

    test('disposing the player releases it', () async {
      await download(alpha, heard);
      await player.play(alpha, heard);
      await states.markPlayed(alpha.feedUrl, 'Heard');
      await settle();
      await player.dispose();
      await settle();
      expect(await get(alpha, heard), isNull);
    });

    test('turning the setting off while it waits keeps the download and '
        'its file', () async {
      final name = await download(alpha, heard);
      await player.play(alpha, heard);
      await states.markPlayed(alpha.feedUrl, 'Heard');
      await settle();
      await settings.setDeleteAfterListening(false);
      await player.play(alpha, other);
      await settle();
      expect(await get(alpha, heard), isNotNull);
      expect(File('${dir.path}/$name').existsSync(), isTrue);
    });

    test(
      'a download that was replaced while it waited is not deleted',
      () async {
        await download(alpha, heard);
        await player.play(alpha, heard);
        await states.markPlayed(alpha.feedUrl, 'Heard');
        await settle();
        // The attempt fails and is retried: a new attempt owns the row.
        final first = (await get(alpha, heard))!.attemptId;
        await db
            .update(db.downloads)
            .write(
              const DownloadsCompanion(
                state: Value('failed'),
                error: Value('network'),
              ),
            );
        await manager.retry(alpha.feedUrl, 'Heard');
        await manager.idle;
        expect((await get(alpha, heard))!.attemptId, isNot(first));
        await player.play(alpha, other);
        await settle();
        expect(await get(alpha, heard), isNotNull);
      },
    );
  });

  test('with the setting off nothing is deleted', () async {
    await download(alpha, heard);
    await settings.setDeleteAfterListening(false);
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNotNull);
  });

  test('the setting is on by default', () async {
    expect(const PlaybackSettings().deleteAfterListening, isTrue);
    expect((await settings.watch().first).deleteAfterListening, isTrue);
  });

  test('marking an episode played again is not a new transition', () async {
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    await download(alpha, heard); // requested after it was played
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNotNull);
  });

  test('a failure while asking does not stop later events', () async {
    await download(alpha, heard);
    await download(alpha, other);
    manager.failNextGet = true;
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    await states.markPlayed(alpha.feedUrl, 'Other');
    await settle();
    expect(await get(alpha, other), isNull);
  });

  test('after dispose nothing is deleted', () async {
    await download(alpha, heard);
    await service.dispose();
    await states.markPlayed(alpha.feedUrl, 'Heard');
    await settle();
    expect(await get(alpha, heard), isNotNull);
  });

  test('a natural end through the progress tracker: held while the episode '
      'is loaded, deleted when the next one loads', () async {
    await download(alpha, heard);
    final tracker = ListeningProgressTracker(player, states);
    addTearDown(tracker.dispose);
    await player.play(alpha, heard);
    player.emit(player.state.copyWith(playing: false, completed: true));
    await tracker.flush();
    await settle();
    expect((await states.get(alpha.feedUrl, 'Heard')).played, isTrue);
    expect(await get(alpha, heard), isNotNull);

    await player.play(alpha, other);
    await settle();
    expect(await get(alpha, heard), isNull);
  });
}

/// The real manager whose next [get] can fail.
class _Manager extends DriftDownloadManager {
  // ignore: use_super_parameters
  _Manager(AppDatabase db, FakeDownloader downloader, settings)
    : super(db, downloader, settings, userAgent: 'test');

  bool failNextGet = false;

  @override
  Future<EpisodeDownload?> get(Uri feedUrl, String guid) {
    if (failNextGet) {
      failNextGet = false;
      throw StateError('disk');
    }
    return super.get(feedUrl, guid);
  }
}
