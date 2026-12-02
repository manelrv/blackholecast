// Verifier probes (L15), adapted to the L16 boundary. The services no longer
// take callbacks or the player: reasons are declared and decided by the
// download manager in one transaction, and the player pins episodes in the
// manager (a fake player does it through `FakeEpisodePlayer(files:)`). The
// probes run on the real manager over a fake engine so the real
// transactions decide.
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_download_settings_repository.dart';
import 'package:blackholecast/data/downloads/drift_auto_downloader.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/delete_after_listening.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show ApplyInterceptor, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_download_manager.dart';
import 'support/fake_downloader.dart';
import 'support/fake_episode_player.dart';
import 'support/fake_playback_settings_repository.dart';
import 'support/pump_app.dart';
import 'support/select_gate.dart';

void main() {
  final podcast = podcastOf('Alpha');
  final feed = podcast.feedUrl;
  final heard = episodeOf('Heard');
  final other = episodeOf('Other');
  final now = DateTime.utc(2026, 5, 1);

  late SelectGate gate;
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late _Manager manager;

  setUp(() async {
    gate = SelectGate();
    db = AppDatabase(NativeDatabase.memory().interceptWith(gate));
    dir = await Directory.systemTemp.createTemp('automation_safety');
    downloader = FakeDownloader(dir.path);
    manager = _Manager(
      db,
      downloader,
      DriftPlaybackSettingsRepository(db),
      clock: () => now,
    );
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feed.toString(),
            title: 'Alpha',
            type: 'episodic',
            addedAt: now,
            updatedAt: now,
            deviceId: 'test',
          ),
        );
    await manager.start();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> download(Episode e, {bool auto = false}) async {
    await manager.enqueue(podcast, e, auto: auto);
    await downloader.complete(downloader.requests.last.taskId);
    await manager.idle;
  }

  test('deferred delete decides again after the unpin, even when the '
      'episode is loaded again during its read', () async {
    final states = DriftEpisodeStateRepository(db);
    final player = FakeEpisodePlayer(files: manager);
    final service = DeleteAfterListening(states: states, downloads: manager);
    addTearDown(service.dispose);
    await download(heard);
    await player.play(podcast, heard);
    await states.markPlayed(feed, heard.guid);
    await pumpEventQueue();
    await service.idle;
    await manager.idle;
    gate.match = (sql, _) => sql.contains('FROM "settings"');
    await player.play(podcast, other); // unpins heard: decided again, held
    await gate.entered.future.timeout(const Duration(seconds: 5));
    await player.play(podcast, heard); // pinned again during that read
    gate.release.complete();
    await pumpEventQueue();
    await service.idle;
    await manager.idle;
    expect(await manager.get(feed, heard.guid), isNotNull);
  });

  test(
    'marking an already-played episode is not a new played transition',
    () async {
      final db2 = AppDatabase(NativeDatabase.memory());
      addTearDown(db2.close);
      final states = DriftEpisodeStateRepository(db2);
      await states.markPlayed(feed, heard.guid);
      final downloads = FakeDownloadManager([
        EpisodeDownload(
          feedUrl: feed,
          guid: heard.guid,
          status: DownloadStatus.downloaded,
          createdAt: now,
        ),
      ]);
      final service = DeleteAfterListening(
        states: states,
        downloads: downloads,
      );
      addTearDown(service.dispose);
      await states.markPlayed(feed, heard.guid);
      await pumpEventQueue();
      await service.idle;
      expect(await downloads.get(feed, heard.guid), isNotNull);
    },
  );

  test(
    'lowering the keep limit takes effect without an unrelated event',
    () async {
      // `heard` is older than `other`.
      await download(heard, auto: true);
      final later = DriftDownloadManager(
        db,
        downloader,
        FakePlaybackSettingsRepository(),
        userAgent: 'test',
        clock: () => now.add(const Duration(days: 1)),
      );
      addTearDown(later.dispose);
      await later.enqueue(podcast, other, auto: true);
      await downloader.complete(downloader.requests.last.taskId);
      await later.idle;
      final settings = DriftPodcastDownloadSettingsRepository(db);
      final auto = DriftAutoDownloader(db, manager);
      addTearDown(auto.dispose);
      await auto.run();
      await pumpEventQueue();
      await auto.idle;
      expect((await manager.watchAll().first).map((d) => d.guid).toSet(), {
        heard.guid,
        other.guid,
      });
      await settings.setKeepLimit(feed, 1);
      await pumpEventQueue();
      await auto.idle;
      await manager.idle;
      expect((await manager.watchAll().first).map((d) => d.guid), [other.guid]);
    },
  );

  test(
    'a later enqueue failure does not replay an accepted then deleted download',
    () async {
      final settings = DriftPodcastDownloadSettingsRepository(
        db,
        clock: () => now.subtract(const Duration(days: 2)),
      );
      await settings.setAutoDownload(feed, true);
      for (final (i, guid) in [heard.guid, other.guid].indexed) {
        await db
            .into(db.episodes)
            .insert(
              EpisodesCompanion.insert(
                feedUrl: feed.toString(),
                guid: guid,
                feedIndex: i,
                title: guid,
                enclosureUrl: 'https://example.com/$guid.mp3',
                type: 'full',
                firstSeenAt: Value(now),
                publishedAt: Value(now.subtract(Duration(hours: i))),
              ),
            );
      }
      manager.failFor = {other.guid};
      final auto = DriftAutoDownloader(db, manager, clock: () => now);
      addTearDown(auto.dispose);
      await auto.run();
      expect(await manager.get(feed, heard.guid), isNotNull);
      await manager.delete(feed, heard.guid);
      manager.failFor = {};
      await auto.run();
      expect(manager.attempts, [heard.guid, other.guid, other.guid]);
      expect(await manager.get(feed, heard.guid), isNull);
      expect(await manager.get(feed, other.guid), isNotNull);
    },
  );
}

/// The real manager that records every enqueue attempt and can fail some.
class _Manager extends DriftDownloadManager {
  // ignore: use_super_parameters
  _Manager(
    AppDatabase db,
    FakeDownloader downloader,
    DriftPlaybackSettingsRepository settings, {
    super.clock,
  }) : super(db, downloader, settings, userAgent: 'test');

  Set<String> failFor = {};
  final attempts = <String>[];

  @override
  Future<void> enqueue(
    Podcast podcast,
    Episode episode, {
    bool auto = false,
    bool temporary = false,
    AutoEnqueueGuard? guard,
  }) async {
    if (auto) attempts.add(episode.guid);
    if (failFor.contains(episode.guid)) throw StateError('queue');
    return super.enqueue(
      podcast,
      episode,
      auto: auto,
      temporary: temporary,
      guard: guard,
    );
  }
}
