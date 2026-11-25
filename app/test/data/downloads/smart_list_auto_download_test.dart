import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_download_settings_repository.dart';
import 'package:blackholecast/data/database/drift_smart_list_repository.dart';
import 'package:blackholecast/data/downloads/drift_auto_downloader.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/downloader.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feedA = Uri.parse('https://a.example.com/feed');
final _feedB = Uri.parse('https://b.example.com/feed');
final _t0 = DateTime.utc(2026, 5, 1, 12);

/// List auto-download over the REAL download manager and a fake engine: the
/// same machinery as the per-podcast auto-downloads, driven by smart lists.
void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late DriftDownloadManager manager;
  late DriftAutoDownloader auto;
  late DriftSmartListRepository lists;
  var foreground = true;

  Future<void> storePodcast(Uri feed, {bool removed = false}) => db
      .into(db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: feed.toString(),
          title: 'Podcast ${feed.host}',
          type: 'episodic',
          addedAt: _t0,
          removed: Value(removed),
          updatedAt: _t0,
          deviceId: 'dev',
        ),
      );

  /// Episode [guid] published [day] days into May 2026 (a higher day is
  /// newer).
  Future<void> storeEpisode(Uri feed, String guid, int day) => db
      .into(db.episodes)
      .insert(
        EpisodesCompanion.insert(
          feedUrl: feed.toString(),
          guid: guid,
          feedIndex: day,
          title: 'Episode $guid',
          enclosureUrl: 'https://cdn.example.com/$guid.mp3',
          type: 'full',
          firstSeenAt: Value(_t0),
          publishedAt: Value(DateTime.utc(2026, 4, day)),
        ),
      );

  Future<SmartList> createList({
    int? keep = 2,
    bool autoDownload = true,
    List<String>? podcasts,
    SmartListSort sort = SmartListSort.newest,
  }) async {
    await lists.create(
      name: 'List',
      colour: SmartListColour.sky,
      definition: SmartListDefinition(
        podcasts: podcasts,
        sort: sort,
        autoDownload: autoDownload,
        keep: keep,
      ),
    );
    return (await lists.watchAll().first).single;
  }

  Future<void> markPlayed(Uri feed, String guid) => db
      .into(db.episodeStates)
      .insert(
        EpisodeStatesCompanion.insert(
          feedUrl: feed.toString(),
          guid: guid,
          played: const Value(true),
          updatedAt: _t0,
          deviceId: 'dev',
        ),
      );

  Future<void> archive(Uri feed, String guid) => db
      .into(db.episodeArchive)
      .insert(
        EpisodeArchiveCompanion.insert(
          feedUrl: feed.toString(),
          guid: guid,
          updatedAt: _t0,
          deviceId: 'dev',
        ),
      );

  Podcast domainPodcast(Uri feed) => Podcast(feedUrl: feed, title: 'P');
  Episode domainEpisode(String guid) => Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  );

  List<String> requested() => [
    for (final r in downloader.requests) _guidOfRequest(r),
  ];

  Future<Set<String>> guidsOf(Uri feed) async =>
      (await manager.watchPodcast(feed).first).keys.toSet();

  Future<void> settle() async {
    await pumpEventQueue();
    await auto.idle;
    await manager.idle;
    await pumpEventQueue();
    await auto.idle;
    await manager.idle;
  }

  Future<void> run() async {
    await auto.run();
    await settle();
  }

  /// Completes every engine request so far.
  Future<void> completeAll() async {
    for (final r in List.of(downloader.requests)) {
      await downloader.complete(r.taskId);
    }
    await settle();
  }

  setUp(() async {
    foreground = true;
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('list_auto_download_test');
    downloader = FakeDownloader(dir.path);
    manager = DriftDownloadManager(
      db,
      downloader,
      FakePlaybackSettingsRepository(),
      userAgent: 'test',
      clock: () => _t0,
    );
    await manager.start();
    lists = DriftSmartListRepository(db, clock: () => _t0);
    auto = DriftAutoDownloader(
      db,
      manager,
      clock: () => _t0,
      isForeground: () => foreground,
    );
    await storePodcast(_feedA);
    await storePodcast(_feedB);
    await settle();
  });
  tearDown(() async {
    await auto.dispose();
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('what a list downloads', () {
    test('the first keep unplayed, non-archived episodes in list order, '
        'automatic and Wi-Fi only, decided', () async {
      for (var i = 1; i <= 5; i++) {
        await storeEpisode(_feedA, 'e$i', i);
      }
      await markPlayed(_feedA, 'e5');
      await createList(keep: 2);
      await run();
      expect(requested(), ['e4', 'e3']);
      for (final r in downloader.requests) {
        expect(r.requiresWifi, isTrue);
      }
      final d = (await manager.get(_feedA, 'e3'))!;
      expect(d.auto, isTrue);
      expect(d.wifiOnly, isTrue);
      expect(await db.select(db.autoDownloadDecisions).get(), isEmpty);
    });

    test('a list ignores the podcast decisions: an episode the podcast rule '
        'skipped is downloaded', () async {
      await storeEpisode(_feedA, 'e1', 1);
      await db
          .into(db.autoDownloadDecisions)
          .insert(
            AutoDownloadDecisionsCompanion.insert(
              feedUrl: _feedA.toString(),
              guid: 'e1',
              decidedAt: _t0,
            ),
          );
      await createList(keep: 1);
      await run();
      expect(requested(), ['e1']);
    });

    test('a request for an episode outside the picks the pass evaluated is '
        'refused', () async {
      await storeEpisode(_feedA, 'e1', 1);
      final list = await createList(keep: 1);
      await settle();
      await manager.cancel(_feedA, 'e1');
      await manager.enqueue(
        domainPodcast(_feedA),
        domainEpisode('e2'),
        auto: true,
        guard: AutoEnqueueGuard.smartList(
          smartListId: list.id,
          picks: {EpisodeRef(_feedA, 'e1')},
          isForeground: () => true,
        ),
      );
      expect(await manager.get(_feedA, 'e2'), isNull);
    });

    test('the list order decides: oldest first, across podcasts', () async {
      await storeEpisode(_feedA, 'a1', 3);
      await storeEpisode(_feedB, 'b1', 1);
      await storeEpisode(_feedB, 'b2', 2);
      await createList(keep: 2, sort: SmartListSort.oldest);
      await run();
      expect(requested(), ['b1', 'b2']);
    });

    test('a list with auto-download off, a removed podcast and an app in the '
        'background download nothing', () async {
      await storeEpisode(_feedA, 'e1', 1);
      await storePodcast(
        Uri.parse('https://gone.example.com/feed'),
        removed: true,
      );
      await storeEpisode(Uri.parse('https://gone.example.com/feed'), 'g1', 9);
      await createList(autoDownload: false, keep: null);
      await run();
      expect(downloader.requests, isEmpty);
      await lists.update(
        (await lists.watchAll().first).single.copyWith(
          definition: const SmartListDefinition(autoDownload: true, keep: 5),
        ),
      );
      foreground = false;
      await run();
      expect(downloader.requests, isEmpty);
      foreground = true;
      await run();
      expect(requested(), ['e1']);
    });

    test('decided once: an episode the user deleted is never downloaded '
        'again, and the next one takes the slot only if it is in the top '
        'keep', () async {
      await storeEpisode(_feedA, 'e1', 1);
      await storeEpisode(_feedA, 'e2', 2);
      await createList(keep: 2);
      await run();
      await completeAll();
      expect(requested(), ['e2', 'e1']);
      await manager.delete(_feedA, 'e2');
      await run();
      await run();
      expect(requested(), ['e2', 'e1'], reason: 'e2 is not requested again');
      expect(await guidsOf(_feedA), {'e1'});
    });

    test('an existing manual download is left alone: not requested, not '
        'made automatic', () async {
      await storeEpisode(_feedA, 'e1', 1);
      await manager.enqueue(domainPodcast(_feedA), domainEpisode('e1'));
      await createList(keep: 1);
      await run();
      expect(requested(), ['e1']);
      expect((await manager.get(_feedA, 'e1'))!.auto, isFalse);
    });

    test(
      'a definition that changes triggers a pass without a refresh',
      () async {
        await storeEpisode(_feedA, 'e1', 1);
        await settle();
        await createList(keep: 1);
        await settle();
        expect(requested(), ['e1']);
      },
    );
  });

  group('cleanup', () {
    test('what leaves the list is deleted; manual downloads and automatic '
        'downloads of a podcast are never touched', () async {
      for (var i = 1; i <= 4; i++) {
        await storeEpisode(_feedA, 'e$i', i);
      }
      await storeEpisode(_feedB, 'b1', 1);
      await manager.enqueue(domainPodcast(_feedB), domainEpisode('b1'));
      await manager.enqueue(
        domainPodcast(_feedB),
        domainEpisode('p1'),
        auto: true,
      );
      final list = await createList(keep: 3, podcasts: [_feedA.toString()]);
      await run();
      await completeAll();
      expect(await guidsOf(_feedA), {'e4', 'e3', 'e2'});
      // Keep 1: e3 and e2 leave the list.
      await lists.update(
        list.copyWith(definition: list.definition.copyWith(keep: 1)),
      );
      await settle();
      expect(await guidsOf(_feedA), {'e4'});
      expect(await guidsOf(_feedB), {'b1', 'p1'});
      expect((await manager.get(_feedB, 'b1'))!.auto, isFalse);
    });

    test(
      'the per-podcast keep cleanup does not delete what a list keeps',
      () async {
        for (var i = 1; i <= 3; i++) {
          await storeEpisode(_feedA, 'e$i', i);
        }
        await createList(keep: 3);
        await run();
        await completeAll();
        // Auto-download on for the podcast with keep 1 afterwards.
        final settings = DriftPodcastDownloadSettingsRepository(
          db,
          clock: () => _t0.add(const Duration(days: 365)),
        );
        await settings.setAutoDownload(_feedA, true);
        await settings.setKeepLimit(_feedA, 1);
        await settle();
        expect(await guidsOf(_feedA), {'e1', 'e2', 'e3'});
      },
    );

    test(
      'an episode that leaves the list is cleaned up even when the '
      'per-podcast limit counts it, and the podcast keeps its newest',
      () async {
        for (var i = 1; i <= 3; i++) {
          await storeEpisode(_feedA, 'e$i', i);
        }
        final list = await createList(keep: 3);
        await run();
        await completeAll();
        final settings = DriftPodcastDownloadSettingsRepository(
          db,
          clock: () => _t0.add(const Duration(days: 365)),
        );
        await settings.setAutoDownload(_feedA, true);
        await settings.setKeepLimit(_feedA, 1);
        await settle();
        // The list now keeps only e3; e2 and e1 are the podcast's to limit
        // (limit 1: e2 stays, e1 goes).
        await lists.update(
          list.copyWith(definition: list.definition.copyWith(keep: 1)),
        );
        await settle();
        expect(await guidsOf(_feedA), {'e3', 'e2'});
      },
    );

    test('archiving a list download keeps it; the next eligible episode '
        'takes the freed slot on the next pass', () async {
      for (var i = 1; i <= 3; i++) {
        await storeEpisode(_feedA, 'e$i', i);
      }
      await createList(keep: 2);
      await run();
      await completeAll();
      expect(await guidsOf(_feedA), {'e3', 'e2'});
      await archive(_feedA, 'e3');
      await settle();
      expect(await guidsOf(_feedA), {'e3', 'e2'}, reason: 'e3 stays');
      await run();
      expect(await guidsOf(_feedA), {'e3', 'e2', 'e1'});
    });

    test('eviction does not block re-picking: Keep 2 to 1 to 2', () async {
      await storeEpisode(_feedA, 'e1', 1);
      await storeEpisode(_feedA, 'e2', 2);
      final list = await createList(keep: 2);
      await run();
      await completeAll();
      expect(await guidsOf(_feedA), {'e1', 'e2'});
      await lists.update(
        list.copyWith(definition: list.definition.copyWith(keep: 1)),
      );
      await settle();
      expect(await guidsOf(_feedA), {'e2'});
      await lists.update(
        list.copyWith(definition: list.definition.copyWith(keep: 2)),
      );
      await settle();
      expect(await guidsOf(_feedA), {'e1', 'e2'});
    });

    test('a download the user deleted is not picked again, even when it '
        'was made by a list', () async {
      await storeEpisode(_feedA, 'e1', 1);
      await createList(keep: 1);
      await run();
      await completeAll();
      await manager.delete(_feedA, 'e1');
      await run();
      expect(await guidsOf(_feedA), isEmpty);
    });
  });
}

String _guidOfRequest(DownloadRequest r) {
  final name = r.url.pathSegments.last;
  return name.substring(0, name.lastIndexOf('.'));
}
