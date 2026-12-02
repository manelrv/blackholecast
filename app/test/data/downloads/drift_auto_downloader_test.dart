import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_download_settings_repository.dart';
import 'package:blackholecast/data/downloads/drift_auto_downloader.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/downloader.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feedA = Uri.parse('https://a.example.com/feed');
final _feedB = Uri.parse('https://b.example.com/feed');
final _t0 = DateTime.utc(2026, 5, 1, 12);

/// The auto-downloader over the REAL download manager (and a fake engine):
/// the guarantees (decisions, revalidation, the pin) live in the manager's
/// transactions, so they are tested there, end to end.
void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late _Manager manager;
  late DriftPodcastDownloadSettingsRepository settings;
  late DriftAutoDownloader auto;
  var now = _t0;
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

  Future<void> storeEpisode(
    Uri feed,
    String guid, {
    DateTime? seen,
    DateTime? published,
    int index = 0,
  }) => db
      .into(db.episodes)
      .insert(
        EpisodesCompanion.insert(
          feedUrl: feed.toString(),
          guid: guid,
          feedIndex: index,
          title: 'Episode $guid',
          enclosureUrl: 'https://cdn.example.com/$guid.mp3',
          type: 'full',
          firstSeenAt: Value(seen),
          publishedAt: Value(published),
        ),
      );

  Future<void> dropEpisode(Uri feed, String guid) =>
      (db.delete(db.episodes)..where(
            (e) => e.feedUrl.equals(feed.toString()) & e.guid.equals(guid),
          ))
          .go();

  Future<void> enable(Uri feed, {DateTime? at, int? keep}) async {
    final repo = DriftPodcastDownloadSettingsRepository(
      db,
      clock: () => at ?? _t0,
    );
    await repo.setAutoDownload(feed, true);
    if (keep != null) await repo.setKeepLimit(feed, keep);
  }

  Future<Set<String>> decisions(Uri feed) async => {
    for (final d in await (db.select(
      db.autoDownloadDecisions,
    )..where((d) => d.feedUrl.equals(feed.toString()))).get())
      d.guid,
  };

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

  /// The episodes that have a download of any state, from one podcast.
  Future<Set<String>> guidsOf(Uri feed) async =>
      (await manager.watchPodcast(feed).first).keys.toSet();

  Future<Set<String>> autoGuidsOf(Uri feed) async => {
    for (final d in (await manager.watchPodcast(feed).first).values)
      if (d.auto) d.guid,
  };

  /// Requests the engine received, as episode GUIDs, in order.
  List<String> requested() => [
    for (final r in downloader.requests) _guidOfRequest(r),
  ];

  Podcast domainPodcast(Uri feed) => Podcast(feedUrl: feed, title: 'P');
  Episode domainEpisode(String guid) => Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  );

  /// A completed download: automatic or manual, for the keep limit.
  Future<void> download(
    Uri feed,
    String guid, {
    bool auto = true,
    bool complete = true,
  }) async {
    now = now.add(const Duration(minutes: 1));
    await manager.enqueue(domainPodcast(feed), domainEpisode(guid), auto: auto);
    if (complete) await downloader.complete(downloader.requests.last.taskId);
    await manager.idle;
  }

  Future<void> run() async {
    await auto.run();
    await auto.idle;
    await manager.idle;
  }

  Future<void> settle() async {
    await pumpEventQueue();
    await auto.idle;
    await manager.idle;
    await pumpEventQueue();
    await auto.idle;
  }

  DateTime ago(int days, [int hours = 0]) =>
      _t0.subtract(Duration(days: days, hours: hours));

  setUp(() async {
    now = _t0;
    foreground = true;
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('auto_downloader_test');
    downloader = FakeDownloader(dir.path);
    manager = _Manager(
      db,
      downloader,
      FakePlaybackSettingsRepository(),
      clock: () => now,
    );
    await manager.start();
    settings = DriftPodcastDownloadSettingsRepository(db, clock: () => now);
    auto = DriftAutoDownloader(
      db,
      manager,
      clock: () => _t0,
      isForeground: () => foreground,
    );
    await storePodcast(_feedA);
    await storePodcast(_feedB);
  });
  tearDown(() async {
    await auto.dispose();
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('candidates', () {
    test('a new episode of a podcast with auto-download on is requested '
        'automatically (Wi-Fi only)', () async {
      await enable(_feedA, at: ago(0, 3));
      await storeEpisode(_feedA, 'new', seen: ago(0, 1), published: ago(0, 2));
      await run();
      expect(requested(), ['new']);
      expect(downloader.requests.single.requiresWifi, isTrue);
      final d = (await manager.get(_feedA, 'new'))!;
      expect(d.auto, isTrue);
      expect(d.wifiOnly, isTrue);
    });

    test('nothing retroactive: episodes first seen before auto-download was '
        'turned on are not downloaded, one seen at that instant is', () async {
      await storeEpisode(_feedA, 'old', seen: ago(0, 1), published: ago(0, 1));
      await storeEpisode(
        _feedA,
        'same',
        seen: _t0,
        published: ago(0, 1),
        index: 1,
      );
      await enable(_feedA, at: _t0);
      await run();
      expect(requested(), ['same']);
    });

    test('a podcast with auto-download off downloads nothing and decides '
        'nothing', () async {
      await storeEpisode(_feedA, 'new', seen: ago(0, 1), published: ago(0, 1));
      await run();
      expect(downloader.requests, isEmpty);
      expect(await decisions(_feedA), isEmpty);
    });

    test('enable, disable, enable: what appeared while it was off is never '
        'downloaded; what appears after the second enable is', () async {
      await enable(_feedA, at: ago(3));
      await settings.setAutoDownload(_feedA, false);
      await storeEpisode(_feedA, 'while-off', seen: ago(1), published: ago(1));
      await run();
      expect(downloader.requests, isEmpty);
      now = _t0;
      await settings.setAutoDownload(_feedA, true);
      await run();
      expect(downloader.requests, isEmpty, reason: 'nothing retroactive');
      now = _t0.add(const Duration(hours: 2));
      await storeEpisode(_feedA, 'after', seen: now, published: _t0, index: 1);
      await run();
      expect(requested(), ['after']);
    });

    test('older than 14 days is skipped for good, exactly 14 days is '
        'downloaded', () async {
      await enable(_feedA, at: ago(3));
      await storeEpisode(_feedA, 'stale', seen: ago(1), published: ago(15));
      await storeEpisode(
        _feedA,
        'edge',
        seen: ago(1),
        published: ago(14),
        index: 1,
      );
      await run();
      expect(requested(), ['edge']);
      expect(await decisions(_feedA), {'stale', 'edge'});
    });

    test('an episode published in the future waits undecided and is taken '
        'once its date comes', () async {
      await enable(_feedA, at: ago(3));
      await storeEpisode(
        _feedA,
        'soon',
        seen: ago(1),
        published: _t0.add(const Duration(days: 1)),
      );
      await run();
      expect(downloader.requests, isEmpty);
      expect(await decisions(_feedA), isEmpty);
      await auto.dispose();
      auto = DriftAutoDownloader(
        db,
        manager,
        clock: () => _t0.add(const Duration(days: 2)),
      );
      await run();
      expect(requested(), ['soon']);
    });

    test('an undated episode counts by when it was first seen', () async {
      await enable(_feedA, at: ago(30));
      await storeEpisode(_feedA, 'recent', seen: ago(2));
      await storeEpisode(_feedA, 'ancient', seen: ago(20), index: 1);
      await run();
      expect(requested(), ['recent']);
    });

    test(
      'an episode stored before v4 (no first_seen_at) never qualifies',
      () async {
        await enable(_feedA, at: ago(3));
        await storeEpisode(_feedA, 'legacy', published: ago(1));
        await run();
        expect(downloader.requests, isEmpty);
      },
    );

    test('played episodes are skipped for good', () async {
      await enable(_feedA, at: ago(3));
      await storeEpisode(_feedA, 'heard', seen: ago(1), published: ago(1));
      await storeEpisode(
        _feedA,
        'fresh',
        seen: ago(1),
        published: ago(1),
        index: 1,
      );
      await markPlayed(_feedA, 'heard');
      await run();
      expect(requested(), ['fresh']);
      expect(await decisions(_feedA), {'heard', 'fresh'});
    });

    test('archived episodes are skipped for good (S24)', () async {
      await enable(_feedA, at: ago(3));
      await storeEpisode(_feedA, 'hidden', seen: ago(1), published: ago(1));
      await storeEpisode(
        _feedA,
        'fresh',
        seen: ago(1),
        published: ago(1),
        index: 1,
      );
      await archive(_feedA, 'hidden');
      await run();
      expect(requested(), ['fresh']);
      expect(await decisions(_feedA), {'hidden', 'fresh'});
    });

    test('an episode that already has a download (any state) is skipped for '
        'good', () async {
      await enable(_feedA, at: ago(3));
      await storeEpisode(_feedA, 'have', seen: ago(1), published: ago(1));
      await storeEpisode(
        _feedA,
        'failed',
        seen: ago(1),
        published: ago(1),
        index: 1,
      );
      await download(_feedA, 'have', auto: false);
      await download(_feedA, 'failed', auto: false, complete: false);
      downloader.fail(downloader.requests.last.taskId, DownloadFailure.network);
      await manager.idle;
      final before = downloader.requests.length;
      await run();
      expect(downloader.requests, hasLength(before));
      expect(await decisions(_feedA), {'have', 'failed'});
    });

    test('only the newest keep-limit candidates are requested; the others '
        'are skipped for good', () async {
      await enable(_feedA, at: ago(3), keep: 2);
      for (final (i, d) in [3, 1, 2, 5].indexed) {
        await storeEpisode(
          _feedA,
          'e$d',
          seen: ago(1),
          published: ago(d),
          index: i,
        );
      }
      await run();
      expect(requested().toSet(), {'e1', 'e2'});
      expect(await decisions(_feedA), {'e1', 'e2', 'e3', 'e5'});
      await run();
      expect(downloader.requests, hasLength(2));
    });

    test(
      'podcasts are handled independently, each with its own limit',
      () async {
        await enable(_feedA, at: ago(3), keep: 1);
        await enable(_feedB, at: ago(3), keep: 2);
        for (final feed in [_feedA, _feedB]) {
          await storeEpisode(feed, 'x', seen: ago(1), published: ago(1));
          await storeEpisode(
            feed,
            'y',
            seen: ago(1),
            published: ago(2),
            index: 1,
          );
        }
        await run();
        expect(await guidsOf(_feedA), {'x'});
        expect(await guidsOf(_feedB), {'x', 'y'});
      },
    );

    test('a tombstoned podcast, or settings without a podcast row, are '
        'skipped', () async {
      final gone = Uri.parse('https://gone.example.com/feed');
      final nobody = Uri.parse('https://nobody.example.com/feed');
      await storePodcast(gone, removed: true);
      for (final feed in [gone, nobody]) {
        await enable(feed, at: ago(3));
        await storeEpisode(feed, 'g', seen: ago(1), published: ago(1));
      }
      await run();
      expect(downloader.requests, isEmpty);
    });
  });

  group('decisions', () {
    test(
      'an accepted episode that is deleted is not downloaded again',
      () async {
        await enable(_feedA, at: ago(5));
        await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
        await run();
        await manager.delete(_feedA, 'a');
        await run();
        expect(downloader.requests, hasLength(1));
        expect(await guidsOf(_feedA), isEmpty);
        expect(await decisions(_feedA), {'a'});
      },
    );

    test('an accepted episode whose download failed and was removed is not '
        'replayed', () async {
      await enable(_feedA, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
      await run();
      downloader.fail(
        downloader.requests.single.taskId,
        DownloadFailure.network,
      );
      await manager.idle;
      await manager.delete(_feedA, 'a');
      await run();
      expect(downloader.requests, hasLength(1));
    });

    test('a GUID that leaves the feed and returns is not new again', () async {
      await enable(_feedA, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(2), published: ago(2));
      await run();
      await manager.delete(_feedA, 'a');
      await dropEpisode(_feedA, 'a');
      await run();
      await storeEpisode(_feedA, 'a', seen: ago(0, 1), published: ago(2));
      await run();
      expect(downloader.requests, hasLength(1));
    });

    test('a later episode is downloaded', () async {
      await enable(_feedA, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(2), published: ago(2));
      await run();
      await storeEpisode(
        _feedA,
        'b',
        seen: ago(0, 1),
        published: ago(0, 1),
        index: 1,
      );
      await run();
      expect(requested(), ['a', 'b']);
    });

    test('a request that failed before the manager stored anything leaves '
        'no decision; the next pass retries it and the other podcasts still '
        'run', () async {
      await enable(_feedA, at: ago(5));
      await enable(_feedB, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
      await storeEpisode(_feedB, 'b', seen: ago(1), published: ago(1));
      manager.failFor = {'a'};
      await run();
      expect(await guidsOf(_feedB), {'b'});
      expect(await decisions(_feedA), isEmpty);
      expect(await decisions(_feedB), {'b'});
      manager.failFor = {};
      await run();
      expect(await guidsOf(_feedA), {'a'});
      expect(await decisions(_feedA), {'a'});
    });

    test('an engine refusal fails the row but keeps the decision', () async {
      await enable(_feedA, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
      downloader.acceptEnqueue = false;
      await run();
      expect((await manager.get(_feedA, 'a'))!.status, DownloadStatus.failed);
      downloader.acceptEnqueue = true;
      await run();
      expect(downloader.requests, hasLength(1));
      expect(await decisions(_feedA), {'a'});
    });
  });

  group('what changes while a request waits for the manager', () {
    Future<void> startAndChange(Future<void> Function() change) async {
      final gate = Completer<void>();
      manager.gate = gate.future;
      final pass = auto.run();
      await pumpEventQueue();
      await change();
      gate.complete();
      await pass;
      await auto.idle;
      await manager.idle;
    }

    setUp(() async {
      await enable(_feedA, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
    });

    test(
      'auto-download turned off: nothing is accepted, no decision',
      () async {
        await startAndChange(() => settings.setAutoDownload(_feedA, false));
        expect(downloader.requests, isEmpty);
        expect(await guidsOf(_feedA), isEmpty);
        expect(await decisions(_feedA), isEmpty);
      },
    );

    test('turned off and on again (another generation): the old pass '
        'enqueues nothing', () async {
      await startAndChange(() async {
        await settings.setAutoDownload(_feedA, false);
        await settings.setAutoDownload(_feedA, true);
      });
      expect(downloader.requests, isEmpty);
    });

    test('the episode played: not accepted', () async {
      await startAndChange(() => markPlayed(_feedA, 'a'));
      expect(downloader.requests, isEmpty);
    });

    test('the episode archived: not accepted', () async {
      await startAndChange(() => archive(_feedA, 'a'));
      expect(downloader.requests, isEmpty);
    });

    test('the podcast unsubscribed: not accepted', () async {
      await startAndChange(
        () =>
            (db.update(db.podcasts)
                  ..where((p) => p.feedUrl.equals(_feedA.toString())))
                .write(const PodcastsCompanion(removed: Value(true))),
      );
      expect(downloader.requests, isEmpty);
    });

    test('the app goes to the background: not accepted, and the pass '
        'stops', () async {
      await startAndChange(() async => foreground = false);
      expect(downloader.requests, isEmpty);
      expect(await decisions(_feedA), isEmpty);
    });
  });

  group('foreground gate', () {
    test(
      'a pass in the background does nothing; the next resume does it',
      () async {
        await enable(_feedA, at: ago(5));
        await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
        foreground = false;
        await run();
        expect(downloader.requests, isEmpty);
        expect(await decisions(_feedA), isEmpty);
        foreground = true;
        await run();
        expect(requested(), ['a']);
      },
    );

    test(
      'a pass that finds the app backgrounded part way leaves the rest',
      () async {
        await enable(_feedA, at: ago(5));
        await enable(_feedB, at: ago(5));
        await storeEpisode(_feedA, 'a', seen: ago(1), published: ago(1));
        await storeEpisode(_feedB, 'b', seen: ago(1), published: ago(1));
        manager.beforeEnqueue = (_) => foreground = false;
        await run();
        expect(downloader.requests, isEmpty, reason: 'refused inside');
        manager.beforeEnqueue = null;
        foreground = true;
        await run();
        expect(await guidsOf(_feedA), {'a'});
        expect(await guidsOf(_feedB), {'b'});
      },
    );
  });

  group('running', () {
    test('calls while a run is in progress share it and trigger one more '
        'pass that sees what was stored meanwhile', () async {
      await enable(_feedA, at: ago(5));
      await storeEpisode(_feedA, 'a', seen: ago(2), published: ago(2));
      final gate = Completer<void>();
      manager.gate = gate.future;
      final first = auto.run();
      await pumpEventQueue();
      await storeEpisode(
        _feedA,
        'b',
        seen: ago(0, 1),
        published: ago(0, 1),
        index: 1,
      );
      final second = auto.run();
      manager.gate = null;
      gate.complete();
      await Future.wait([first, second]);
      await auto.idle;
      expect(requested(), ['a', 'b']);
    });
  });

  group('keep limit', () {
    Future<void> store(Uri feed, String guid, int daysAgo) => storeEpisode(
      feed,
      guid,
      seen: ago(daysAgo),
      published: ago(daysAgo),
      index: daysAgo,
    );

    test('deletes the oldest automatic downloads beyond the limit, with '
        'their files', () async {
      for (final (g, d) in [('d1', 1), ('d2', 2), ('d3', 3), ('d4', 4)]) {
        await store(_feedA, g, d);
      }
      for (final g in ['d4', 'd3', 'd1']) {
        await download(_feedA, g);
      }
      await settings.setKeepLimit(_feedA, 2);
      await settle();
      expect(await guidsOf(_feedA), {'d1', 'd3'});
      expect(
        dir.listSync().whereType<File>(),
        hasLength(2),
        reason: 'the deleted download took its file with it',
      );
    });

    test(
      'lowering the limit prunes at once; raising it deletes nothing',
      () async {
        for (var i = 1; i <= 3; i++) {
          await store(_feedA, 'e$i', i);
          await download(_feedA, 'e$i');
        }
        await settle();
        expect(await guidsOf(_feedA), {'e1', 'e2', 'e3'});
        await settings.setKeepLimit(_feedA, 1);
        await settle();
        expect(await guidsOf(_feedA), {'e1'});
        await settings.setKeepLimit(_feedA, 10);
        await settle();
        expect(await guidsOf(_feedA), {'e1'});
      },
    );

    test('never touches manual downloads, which do not count', () async {
      for (final (g, d) in [('m', 9), ('a1', 1), ('a2', 2)]) {
        await store(_feedA, g, d);
      }
      await download(_feedA, 'm', auto: false);
      await download(_feedA, 'a1');
      await download(_feedA, 'a2');
      await settings.setKeepLimit(_feedA, 1);
      await settle();
      expect(await guidsOf(_feedA), {'m', 'a1'});
    });

    test('a download that appears over the limit prunes the oldest', () async {
      await settings.setKeepLimit(_feedA, 1);
      await store(_feedA, 'old', 5);
      await store(_feedA, 'new', 1);
      await download(_feedA, 'old');
      await settle();
      expect(await autoGuidsOf(_feedA), {'old'});
      await download(_feedA, 'new', complete: false);
      await settle();
      expect(await autoGuidsOf(_feedA), {'new'});
    });

    test('the default limit is 3 and limits are per podcast', () async {
      for (var i = 1; i <= 4; i++) {
        await store(_feedA, 'e$i', i);
        await download(_feedA, 'e$i');
      }
      await settings.setKeepLimit(_feedB, 2);
      for (var i = 1; i <= 3; i++) {
        await store(_feedB, 'e$i', i);
        await download(_feedB, 'e$i');
      }
      await settle();
      expect(await guidsOf(_feedA), {'e1', 'e2', 'e3'});
      expect(await guidsOf(_feedB), {'e1', 'e2'});
    });

    test('an episode held by the player is not deleted; it goes when the '
        'player lets go', () async {
      await store(_feedA, 'new', 1);
      await store(_feedA, 'old', 5);
      await download(_feedA, 'old');
      await download(_feedA, 'new');
      manager.pin(_feedA, 'old');
      await settings.setKeepLimit(_feedA, 1);
      await settle();
      expect(await guidsOf(_feedA), {'new', 'old'});
      manager.unpin(_feedA, 'old');
      await settle();
      expect(await guidsOf(_feedA), {'new'});
    });

    test(
      'a pending deletion is dropped when the limit is raised meanwhile',
      () async {
        await store(_feedA, 'new', 1);
        await store(_feedA, 'old', 5);
        await download(_feedA, 'old');
        await download(_feedA, 'new');
        manager.pin(_feedA, 'old');
        await settings.setKeepLimit(_feedA, 1);
        await settle();
        await settings.setKeepLimit(_feedA, 3);
        await settle();
        manager.unpin(_feedA, 'old');
        await settle();
        expect(await guidsOf(_feedA), {'new', 'old'});
      },
    );

    test('a download whose episode row is gone is ordered by its request '
        'time', () async {
      await download(_feedA, 'older');
      await download(_feedA, 'newer');
      await db.delete(db.episodes).go();
      await settings.setKeepLimit(_feedA, 1);
      await settle();
      expect(await guidsOf(_feedA), {'newer'});
    });

    test('turning auto-download off deletes nothing', () async {
      await enable(_feedA, at: ago(5), keep: 3);
      for (var i = 1; i <= 3; i++) {
        await store(_feedA, 'e$i', i);
        await download(_feedA, 'e$i');
      }
      await settle();
      await settings.setAutoDownload(_feedA, false);
      await settle();
      expect(await guidsOf(_feedA), {'e1', 'e2', 'e3'});
    });
  });
}

/// The GUID of an engine request: the test enclosures are named after it.
String _guidOfRequest(DownloadRequest r) {
  final name = r.url.pathSegments.last;
  return name.substring(0, name.lastIndexOf('.'));
}

/// The real manager with hooks to fail, delay or observe an enqueue before it
/// reaches the manager's own queue.
class _Manager extends DriftDownloadManager {
  // ignore: use_super_parameters
  _Manager(
    AppDatabase db,
    FakeDownloader downloader,
    FakePlaybackSettingsRepository settings, {
    super.clock,
  }) : super(db, downloader, settings, userAgent: 'test');

  Set<String> failFor = {};
  Future<void>? gate;
  void Function(Episode)? beforeEnqueue;

  @override
  Future<void> enqueue(
    Podcast podcast,
    Episode episode, {
    bool auto = false,
    bool temporary = false,
    AutoEnqueueGuard? guard,
  }) async {
    beforeEnqueue?.call(episode);
    await gate;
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
