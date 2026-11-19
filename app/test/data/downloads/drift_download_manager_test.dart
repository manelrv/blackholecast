import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/downloader.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feedA = Uri.parse('https://a.example.com/feed');
final _feedB = Uri.parse('https://b.example.com/feed');
const _ua = 'BlackholeCast/test';

Episode _episode(String guid, {int? length = 1000, String ext = 'mp3'}) =>
    Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(
        url: Uri.parse('https://cdn.example.com/$guid.$ext'),
        lengthBytes: length,
        mimeType: 'audio/mpeg',
      ),
    );

Podcast _podcast(Uri feed, [List<Episode> episodes = const []]) =>
    Podcast(feedUrl: feed, title: 'P', episodes: episodes);

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late FakePlaybackSettingsRepository settings;
  late DriftDownloadManager manager;
  var now = DateTime.utc(2026, 5, 1, 10);

  Future<void> storeEpisode(Uri feed, Episode e) => db
      .into(db.episodes)
      .insert(
        EpisodesCompanion.insert(
          feedUrl: feed.toString(),
          guid: e.guid,
          feedIndex: 0,
          title: e.title,
          enclosureUrl: e.enclosure.url.toString(),
          enclosureLengthBytes: Value(e.enclosure.lengthBytes),
          enclosureMimeType: Value(e.enclosure.mimeType),
          type: 'full',
        ),
      );

  // The latest attempt for the episode: ids and names change per attempt.
  DownloadRequest requestOf(Uri feed, String guid) => downloader.requests
      .lastWhere((r) => r.taskId.startsWith(downloadKeyHash(feed, guid)));
  String taskOf(Uri feed, String guid) => requestOf(feed, guid).taskId;
  String nameOf(Uri feed, Episode e) => requestOf(feed, e.guid).fileName;
  File fileOf(Uri feed, Episode e) => File('${dir.path}/${nameOf(feed, e)}');

  /// Changes the setting and waits until the manager reacted.
  Future<void> setMobile(bool allow) async {
    await settings.setAllowMobileData(allow);
    await pumpEventQueue();
    await manager.idle;
  }

  Future<EpisodeDownload?> row(Uri feed, String guid) async {
    await manager.idle;
    return manager.get(feed, guid);
  }

  DriftDownloadManager build() => DriftDownloadManager(
    db,
    downloader,
    settings,
    userAgent: _ua,
    clock: () => now,
  );

  Future<void> storePodcast(Uri feed, {bool removed = false}) => db
      .into(db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: feed.toString(),
          title: 'P',
          type: 'episodic',
          addedAt: now,
          removed: Value(removed),
          updatedAt: now,
          deviceId: 'dev',
        ),
      );

  setUp(() async {
    now = DateTime.utc(2026, 5, 1, 10);
    db = AppDatabase(NativeDatabase.memory());
    await storePodcast(_feedA);
    await storePodcast(_feedB);
    dir = await Directory.systemTemp.createTemp('downloads_test');
    downloader = FakeDownloader(dir.path);
    settings = FakePlaybackSettingsRepository();
    manager = build();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('enqueue', () {
    setUp(() => manager.start());
    test('stores a queued row and asks the downloader for the file', () async {
      final e = _episode('g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);

      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.queued);
      expect(d.bytes, 0);
      expect(d.totalBytes, 1000);
      expect(d.createdAt, now);
      expect(d.completedAt, isNull);
      final request = downloader.requests.single;
      expect(request.taskId, taskOf(_feedA, 'g1'));
      expect(request.fileName, nameOf(_feedA, e));
      expect(request.fileName, endsWith('.mp3'));
      expect(request.fileName, isNot(contains('g1')));
      expect(request.url, e.enclosure.url);
      expect(request.headers, {'User-Agent': _ua});
      expect(request.requiresWifi, isTrue);
      final stored = await db.select(db.downloads).getSingle();
      expect(stored.localPath, nameOf(_feedA, e));
      expect(stored.state, 'queued');
    });

    test('asking again while pending or downloaded does nothing', () async {
      final e = _episode('g1');
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e);
      await manager.enqueue(p, e);
      expect(downloader.requests, hasLength(1));
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      await manager.enqueue(p, e);
      expect(downloader.requests, hasLength(1));
      expect(
        (await manager.get(_feedA, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('a downloader that refuses marks the download failed', () async {
      downloader.acceptEnqueue = false;
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.unknown);
    });

    test('the key is the normalized feed URL', () async {
      final e = _episode('g1');
      await manager.enqueue(
        _podcast(Uri.parse('HTTPS://A.example.com:443/feed'), [e]),
        e,
      );
      expect(await row(_feedA, 'g1'), isNotNull);
    });
  });

  group('progress and completion', () {
    late Episode e;
    late String task;
    setUp(() async {
      e = _episode('g1', length: null);
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      task = taskOf(_feedA, 'g1');
    });

    test('running with progress is downloading with a share', () async {
      downloader.running(task, progress: 0.25, expectedBytes: 2000);
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.downloading);
      expect(d.bytes, 500);
      expect(d.totalBytes, 2000);
      expect(d.progress, 0.25);
    });

    test('progress is stored at most once per percent', () async {
      final seen = <EpisodeDownload>[];
      final sub = manager
          .watchPodcast(_feedA)
          .listen((m) => seen.add(m['g1']!));
      addTearDown(sub.cancel);
      await manager.idle;
      await pumpEventQueue();
      final before = seen.length;
      downloader.running(task, progress: 0.101, expectedBytes: 1000);
      downloader.running(task, progress: 0.1015, expectedBytes: 1000);
      downloader.running(task, progress: 0.1019, expectedBytes: 1000);
      await manager.idle;
      await pumpEventQueue();
      expect(seen.length - before, 1);
      downloader.running(task, progress: 0.11, expectedBytes: 1000);
      await manager.idle;
      await pumpEventQueue();
      expect(seen.length - before, 2);
    });

    test('complete: downloaded, size of the file, forgotten', () async {
      now = DateTime.utc(2026, 5, 1, 11);
      await downloader.complete(task, bytes: 321);
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 321);
      expect(d.totalBytes, 321);
      expect(d.progress, 1);
      expect(d.completedAt, now);
      expect(d.failure, isNull);
      expect(downloader.forgotten, [task]);
      expect(await fileOf(_feedA, e).length(), 321);
    });

    test('complete without a file on disk fails with storage', () async {
      downloader.emit(DownloaderUpdate(task, DownloaderStatus.complete));
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.storage);
    });

    test('failure keeps the reason and removes partial data', () async {
      await fileOf(_feedA, e).writeAsBytes([1, 2, 3]);
      downloader.fail(task, DownloadFailure.network);
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.network);
      expect(fileOf(_feedA, e).existsSync(), isFalse);
      expect(downloader.forgotten, [task]);
    });

    test('paused by the engine shows as paused', () async {
      downloader.emit(DownloaderUpdate(task, DownloaderStatus.paused));
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.paused);
    });

    test('an update of an unknown task cancels it and is dropped', () async {
      downloader.running('stranger', progress: 0.5);
      await manager.idle;
      expect(downloader.canceled, ['stranger']);
      expect(downloader.forgotten, ['stranger']);
      expect(await manager.watchAll().first, hasLength(1));
    });

    test('total bytes counts downloaded episodes only', () async {
      final e2 = _episode('g2', length: null);
      await manager.enqueue(_podcast(_feedA, [e2]), e2);
      downloader.running(taskOf(_feedA, 'g2'), progress: .5, expectedBytes: 9);
      await downloader.complete(task, bytes: 300);
      await manager.idle;
      expect(await manager.watchTotalBytes().first, 300);
      await downloader.complete(taskOf(_feedA, 'g2'), bytes: 50);
      await manager.idle;
      expect(await manager.watchTotalBytes().first, 350);
    });
  });

  group('retry', () {
    setUp(() => manager.start());
    test('a failed download starts again as queued', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.server);
      await manager.idle;

      await manager.retry(_feedA, 'g1');
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.queued);
      expect(d.failure, isNull);
      expect(d.bytes, 0);
      expect(downloader.requests, hasLength(2));
      expect(downloader.requests.last.url, e.enclosure.url);
      expect(
        downloader.requests.last.taskId,
        isNot(downloader.requests.first.taskId),
        reason: 'a retry is a new attempt',
      );
    });

    test('enqueue on a failed download retries it', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await manager.enqueue(_podcast(_feedA, [e]), e);
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
      expect(downloader.requests, hasLength(2));
    });

    test('stays failed when the episode left the feed', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.notFound);
      await manager.idle;
      await db.delete(db.episodes).go(); // no longer stored
      await manager.retry(_feedA, 'g1');
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.notFound);
      expect(downloader.requests, hasLength(1));
    });

    test('does nothing for other states or unknown episodes', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await manager.retry(_feedA, 'g1');
      await manager.retry(_feedA, 'nope');
      await manager.idle;
      expect(downloader.requests, hasLength(1));
      expect(await manager.get(_feedA, 'nope'), isNull);
    });
  });

  group('cancel and delete', () {
    setUp(() => manager.start());
    test('cancel forgets a pending download and its partial file', () async {
      final e = _episode('g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.running(taskOf(_feedA, 'g1'), progress: .3);
      await fileOf(_feedA, e).writeAsBytes([1]);
      await manager.cancel(_feedA, 'g1');

      expect(await row(_feedA, 'g1'), isNull);
      expect(await db.select(db.downloads).get(), isEmpty);
      expect(downloader.canceled, [taskOf(_feedA, 'g1')]);
      expect(fileOf(_feedA, e).existsSync(), isFalse);

      // The engine's late "canceled" report changes nothing.
      downloader.emit(
        DownloaderUpdate(taskOf(_feedA, 'g1'), DownloaderStatus.canceled),
      );
      await manager.idle;
      expect(await manager.watchAll().first, isEmpty);
    });

    test('cancel leaves downloaded and failed ones alone', () async {
      final e = _episode('g1');
      final f = _episode('g2');
      await manager.enqueue(_podcast(_feedA, [e, f]), e);
      await manager.enqueue(_podcast(_feedA, [e, f]), f);
      await downloader.complete(taskOf(_feedA, 'g1'));
      downloader.fail(taskOf(_feedA, 'g2'), DownloadFailure.network);
      await manager.idle;
      await manager.cancel(_feedA, 'g1');
      await manager.cancel(_feedA, 'g2');
      await manager.cancel(_feedA, 'unknown');
      await manager.idle;
      expect(
        (await manager.get(_feedA, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
      expect((await manager.get(_feedA, 'g2'))!.status, DownloadStatus.failed);
      expect(fileOf(_feedA, e).existsSync(), isTrue);
    });

    test('delete removes the file and the row', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      await manager.delete(_feedA, 'g1');
      expect(await row(_feedA, 'g1'), isNull);
      expect(fileOf(_feedA, e).existsSync(), isFalse);
      expect(await manager.watchTotalBytes().first, 0);
    });

    test('delete also stops a pending transfer', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await manager.delete(_feedA, 'g1');
      expect(await row(_feedA, 'g1'), isNull);
      expect(downloader.canceled, [taskOf(_feedA, 'g1')]);
    });

    test('delete of an unknown episode does nothing', () async {
      await manager.delete(_feedA, 'nope');
      await manager.deletePodcast(_feedB);
      await manager.deleteAll();
      expect(downloader.canceled, isEmpty);
    });

    test('deletePodcast removes only that podcast', () async {
      final a1 = _episode('a1');
      final a2 = _episode('a2');
      final b1 = _episode('b1');
      await manager.enqueue(_podcast(_feedA, [a1, a2]), a1);
      await manager.enqueue(_podcast(_feedA, [a1, a2]), a2);
      await manager.enqueue(_podcast(_feedB, [b1]), b1);
      await downloader.complete(taskOf(_feedA, 'a1'));
      await downloader.complete(taskOf(_feedB, 'b1'));
      await manager.idle;

      await manager.deletePodcast(_feedA);
      await manager.idle;
      expect(await manager.get(_feedA, 'a1'), isNull);
      expect(await manager.get(_feedA, 'a2'), isNull);
      expect(await manager.get(_feedB, 'b1'), isNotNull);
      expect(fileOf(_feedA, a1).existsSync(), isFalse);
      expect(fileOf(_feedB, b1).existsSync(), isTrue);
      expect(downloader.canceled, [taskOf(_feedA, 'a2')]);
    });

    test('deleteAll removes everything', () async {
      final a1 = _episode('a1');
      final b1 = _episode('b1');
      await manager.enqueue(_podcast(_feedA, [a1]), a1);
      await manager.enqueue(_podcast(_feedB, [b1]), b1);
      await downloader.complete(taskOf(_feedA, 'a1'));
      await manager.idle;
      await manager.deleteAll();
      expect(await manager.watchAll().first, isEmpty);
      expect(dir.listSync(), isEmpty);
    });
  });

  group('watching', () {
    setUp(() => manager.start());
    test('watchAll lists newest request first, watchPodcast by GUID', () async {
      final a1 = _episode('a1');
      final b1 = _episode('b1');
      final a2 = _episode('a2');
      await manager.enqueue(_podcast(_feedA, [a1, a2]), a1);
      now = now.add(const Duration(minutes: 1));
      await manager.enqueue(_podcast(_feedB, [b1]), b1);
      now = now.add(const Duration(minutes: 1));
      await manager.enqueue(_podcast(_feedA, [a1, a2]), a2);
      await manager.idle;

      expect((await manager.watchAll().first).map((d) => d.guid), [
        'a2',
        'b1',
        'a1',
      ]);
      expect((await manager.watchPodcast(_feedA).first).keys, {'a1', 'a2'});
      expect((await manager.watchPodcast(_feedB).first).keys, {'b1'});
      expect(
        await manager.watchPodcast(Uri.parse('https://z/')).first,
        isEmpty,
      );
    });
  });

  group('Wi-Fi gating (S5)', () {
    test('requests require Wi-Fi unless mobile data is allowed', () async {
      final e = _episode('g1');
      final f = _episode('g2');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e, f]), e);
      await setMobile(true);
      await manager.enqueue(_podcast(_feedA, [e, f]), f);
      expect(downloader.requests.first.requiresWifi, isTrue);
      expect(downloader.requests.last.requiresWifi, isFalse);
    });

    test(
      'an enqueue report alone does not say the network blocked it',
      () async {
        final e = _episode('g1');
        await manager.start();
        await manager.enqueue(_podcast(_feedA, [e]), e);
        expect(downloader.requests.single.requiresWifi, isTrue);
        downloader.enqueued(taskOf(_feedA, 'g1'));
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);

        // It starts when the engine says so.
        downloader.running(
          taskOf(_feedA, 'g1'),
          progress: 0.1,
          expectedBytes: 10,
        );
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloading);
      },
    );

    test('only an explicit pause from the engine shows as paused', () async {
      final e = _episode('g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.emit(
        DownloaderUpdate(taskOf(_feedA, 'g1'), DownloaderStatus.paused),
      );
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.paused);
      downloader.enqueued(taskOf(_feedA, 'g1'));
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });

    test('a task waiting for a free slot stays queued', () async {
      final episodes = [for (var i = 0; i < 4; i++) _episode('g$i')];
      final p = _podcast(_feedA, episodes);
      await manager.start();
      for (final e in episodes) {
        await manager.enqueue(p, e);
      }
      for (var i = 0; i < downloadConcurrency; i++) {
        downloader.running(
          taskOf(_feedA, 'g$i'),
          progress: 0.1,
          expectedBytes: 10,
        );
      }
      downloader.enqueued(taskOf(_feedA, 'g3'));
      expect((await row(_feedA, 'g3'))!.status, DownloadStatus.queued);
    });

    test('with mobile data allowed an enqueued task is queued', () async {
      await settings.setAllowMobileData(true);
      final e = _episode('g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.enqueued(taskOf(_feedA, 'g1'));
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });

    test('toggling mobile data leaves existing transfers alone, new ones follow it', () async {
      await manager.start();
      final a = _episode('g1');
      final b = _episode('g2');
      final c = _episode('g3');
      final p = _podcast(_feedA, [a, b, c]);
      await manager.enqueue(p, a);
      downloader.running(taskOf(_feedA, 'g1'), progress: .3, expectedBytes: 10);
      await manager.idle;
      final idA = taskOf(_feedA, 'g1');

      await setMobile(true);
      expect(downloader.requests, hasLength(1), reason: 'nothing restarted');
      expect(downloader.canceled, isEmpty);
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloading);

      await manager.enqueue(p, b);
      expect(requestOf(_feedA, 'g2').requiresWifi, isFalse);
      expect(
        requestOf(_feedA, 'g1').requiresWifi,
        isTrue,
        reason: 'g1 keeps the policy it was enqueued with',
      );

      await setMobile(false);
      await manager.enqueue(p, c);
      expect(requestOf(_feedA, 'g3').requiresWifi, isTrue);
      expect(requestOf(_feedA, 'g2').requiresWifi, isFalse);
      expect(downloader.requests, hasLength(3));
      expect(downloader.canceled, isEmpty);
      expect(taskOf(_feedA, 'g1'), idA, reason: 'same attempt');
    });

    test('an enqueue report is queued whatever the switch says', () async {
      await manager.start();
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await setMobile(true);
      downloader.enqueued(taskOf(_feedA, 'g1'));
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });

    test('other setting changes restart nothing', () async {
      final e = _episode('g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await settings.setSpeed(1.5);
      await settings.setAllowMobileData(true);
      await settings.setAllowMobileData(false);
      await pumpEventQueue();
      await manager.idle;
      expect(downloader.requests, hasLength(1));
      expect(downloader.canceled, isEmpty);
    });
  });

  group('localPath (S6)', () {
    setUp(() => manager.start());
    test('returns the file of a downloaded episode', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      expect(await manager.localPath(_feedA, 'g1'), fileOf(_feedA, e).path);
    });

    test('a vanished file makes the episode not downloaded', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      await fileOf(_feedA, e).delete();

      expect(await manager.localPath(_feedA, 'g1'), isNull);
      expect(await manager.get(_feedA, 'g1'), isNull);
      expect(await db.select(db.downloads).get(), isEmpty);
    });

    test('is null for pending, failed and unknown episodes', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      expect(await manager.localPath(_feedA, 'g1'), isNull);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      expect(await manager.localPath(_feedA, 'g1'), isNull);
      expect(await manager.localPath(_feedA, 'nope'), isNull);
      expect(await manager.get(_feedA, 'g1'), isNotNull);
    });
  });

  group('start and reconcile (S4)', () {
    test('starts the downloader once and hears its first reports', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.onStart = () async {
        downloader.running(
          taskOf(_feedA, 'g1'),
          progress: 0.5,
          expectedBytes: 10,
        );
      };
      await manager.start();
      expect(downloader.started, 1);
      expect(
        (await row(_feedA, 'g1'))!.status,
        DownloadStatus.downloading,
        reason: 'listening starts before the downloader delivers backlog',
      );
    });

    test('a downloaded record whose file is gone is dropped', () async {
      await manager.start();
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      await fileOf(_feedA, e).delete();

      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(await fresh.get(_feedA, 'g1'), isNull);
      expect(await db.select(db.downloads).get(), isEmpty);
    });

    test('a file without a record is deleted, known ones are kept', () async {
      await manager.start();
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      final orphan = File(
        '${dir.path}/${downloadKeyHash(_feedB, 'zz')}-00000000.mp3',
      )..writeAsBytesSync([1]);
      final pending = _episode('g2');
      await manager.enqueue(_podcast(_feedA, [pending]), pending);
      final partial = fileOf(_feedA, pending)..writeAsBytesSync([1]);

      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(orphan.existsSync(), isFalse);
      expect(fileOf(_feedA, e).existsSync(), isTrue);
      expect(partial.existsSync(), isTrue);
    });

    test('a transfer without a record is cancelled and forgotten', () async {
      downloader.seedTask(
        const DownloaderUpdate('ghost', DownloaderStatus.running),
      );
      await manager.start();
      expect(downloader.canceled, ['ghost']);
      expect(downloader.forgotten, ['ghost']);
    });

    test('a transfer the engine kept stays as it reports', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.seedTask(
        DownloaderUpdate(
          taskOf(_feedA, 'g1'),
          DownloaderStatus.running,
          progress: 0.4,
          expectedBytes: 1000,
        ),
      );
      final requests = downloader.requests.length;
      await manager.start();
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.downloading);
      expect(d.bytes, 400);
      expect(downloader.requests, hasLength(requests));
    });

    test('a transfer that finished while away becomes downloaded', () async {
      final e = _episode('g1', length: null);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await fileOf(_feedA, e).writeAsBytes(List.filled(77, 1));
      downloader.seedTask(
        DownloaderUpdate(
          taskOf(_feedA, 'g1'),
          DownloaderStatus.complete,
          progress: 1,
        ),
      );
      await manager.start();
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 77);
      expect(downloader.forgotten, [taskOf(_feedA, 'g1')]);
    });

    test('a transfer that failed while away becomes failed', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.seedTask(
        DownloaderUpdate(
          taskOf(_feedA, 'g1'),
          DownloaderStatus.failed,
          failure: DownloadFailure.server,
        ),
      );
      await manager.start();
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.server);
    });

    test('a lost transfer starts again from the stored episode', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.known.clear();
      await manager.start();
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
      expect(downloader.requests, hasLength(2));
    });

    test(
      'a lost transfer of an episode that left the feed is dropped',
      () async {
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e);
        await db.delete(db.episodes).go(); // no longer stored
        downloader.known.clear();
        await manager.start();
        expect(await row(_feedA, 'g1'), isNull);
      },
    );

    test('failed records are left as they are', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await manager.start();
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(downloader.requests, hasLength(1));
    });
  });

  group('transfer identity', () {
    setUp(() => manager.start());

    test('every attempt has its own task id and file name', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e);
      await manager.cancel(_feedA, 'g1');
      await manager.enqueue(p, e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await manager.retry(_feedA, 'g1');

      final ids = downloader.requests.map((r) => r.taskId).toList();
      final names = downloader.requests.map((r) => r.fileName).toList();
      expect(ids, hasLength(3));
      expect(ids.toSet(), hasLength(3));
      expect(names.toSet(), hasLength(3));
      for (final r in downloader.requests) {
        expect(r.fileName, startsWith(r.taskId));
        expect(isManagedFileName(r.fileName), isTrue);
      }
      final stored = await db.select(db.downloads).getSingle();
      expect(stored.localPath, names.last, reason: 'the row holds the attempt');
    });

    test(
      'a missing cancel acknowledgement does not hide a later OS cancel',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        final p = _podcast(_feedA, [e]);
        await manager.enqueue(p, e);
        // The user cancels; the engine never acknowledges.
        await manager.cancel(_feedA, 'g1');
        await manager.enqueue(p, e);
        final current = taskOf(_feedA, 'g1');

        // Later the OS cancels the new attempt.
        downloader.emit(DownloaderUpdate(current, DownloaderStatus.canceled));
        final d = await row(_feedA, 'g1');
        expect(d!.status, DownloadStatus.failed, reason: 'not stuck active');
        expect(d.failure, DownloadFailure.unknown);

        await manager.retry(_feedA, 'g1');
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
        expect(downloader.requests, hasLength(3));
      },
    );

    test(
      'a late report of an old attempt does not touch the new one',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        final p = _podcast(_feedA, [e]);
        await manager.enqueue(p, e);
        final old = taskOf(_feedA, 'g1');
        final oldFile = File('${dir.path}/${nameOf(_feedA, e)}')
          ..writeAsBytesSync([9, 9]);
        downloader.fail(old, DownloadFailure.network);
        await manager.idle;
        await manager.retry(_feedA, 'g1');
        final current = taskOf(_feedA, 'g1');
        expect(current, isNot(old));
        final newFile = File('${dir.path}/${nameOf(_feedA, e)}')
          ..writeAsBytesSync(List.filled(1000, 1));
        expect(newFile.path, isNot(oldFile.path));
        final before = (await row(_feedA, 'g1'))!;

        for (final late in [
          DownloaderUpdate(
            old,
            DownloaderStatus.failed,
            failure: DownloadFailure.server,
          ),
          DownloaderUpdate(old, DownloaderStatus.running, progress: 0.9),
          DownloaderUpdate(old, DownloaderStatus.paused),
          DownloaderUpdate(old, DownloaderStatus.canceled),
        ]) {
          downloader.emit(late);
          expect(await row(_feedA, 'g1'), before, reason: '${late.status}');
          expect(newFile.existsSync(), isTrue, reason: '${late.status}');
        }
        expect(downloader.forgotten, contains(old));
        expect(downloader.forgotten, isNot(contains(current)));
        expect(downloader.canceled, isNot(contains(current)));

        // The new attempt still completes normally.
        await downloader.complete(current, bytes: 1000);
        final done = await row(_feedA, 'g1');
        expect(done!.status, DownloadStatus.downloaded);
        expect(done.bytes, 1000);
      },
    );

    test(
      'a late completion of an old attempt never touches the current one',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        final p = _podcast(_feedA, [e]);
        await manager.enqueue(p, e);
        final old = taskOf(_feedA, 'g1');
        final oldPath = '${dir.path}/${nameOf(_feedA, e)}';
        await manager.cancel(_feedA, 'g1');
        await manager.enqueue(p, e);
        final current = taskOf(_feedA, 'g1');
        final currentFile = File('${dir.path}/${nameOf(_feedA, e)}')
          ..writeAsBytesSync([7, 7]);
        final before = (await row(_feedA, 'g1'))!;
        // The cancelled attempt finishes after all: nobody asked for it.
        final oldFile = File(oldPath)..writeAsBytesSync(List.filled(30, 1));

        downloader.emit(DownloaderUpdate(old, DownloaderStatus.complete));
        await manager.idle;

        expect(oldFile.existsSync(), isFalse, reason: 'only its own file goes');
        expect(currentFile.existsSync(), isTrue);
        expect(await row(_feedA, 'g1'), before, reason: 'never adopted');
        expect(taskOf(_feedA, 'g1'), current);
        expect(downloader.canceled, isNot(contains(current)));
        expect(downloader.forgotten, contains(old));
        expect(await manager.localPath(_feedA, 'g1'), isNull);
      },
    );

    test('a late completion of an old attempt is deleted when the current one is done', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e);
      final old = taskOf(_feedA, 'g1');
      final oldPath = '${dir.path}/${nameOf(_feedA, e)}';
      await manager.cancel(_feedA, 'g1');
      await manager.enqueue(p, e);
      final newFile = File('${dir.path}/${nameOf(_feedA, e)}');
      await downloader.complete(taskOf(_feedA, 'g1'), bytes: 1000);
      await manager.idle;
      expect(newFile.existsSync(), isTrue);
      final oldFile = File(oldPath)..writeAsBytesSync([1, 2, 3]);

      downloader.emit(DownloaderUpdate(old, DownloaderStatus.complete));
      await manager.idle;
      expect(oldFile.existsSync(), isFalse);
      expect(newFile.existsSync(), isTrue);
      expect((await manager.get(_feedA, 'g1'))!.bytes, 1000);
    });

    test(
      'a late completion of an old attempt with no row is deleted',
      () async {
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final old = taskOf(_feedA, 'g1');
        final oldFile = File('${dir.path}/${nameOf(_feedA, e)}')
          ..writeAsBytesSync([1, 2, 3]);
        await manager.delete(_feedA, 'g1');
        downloader.emit(DownloaderUpdate(old, DownloaderStatus.complete));
        await manager.idle;
        expect(oldFile.existsSync(), isFalse);
        expect(await manager.get(_feedA, 'g1'), isNull);
      },
    );

    test('an empty file of an old attempt is not adopted', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e);
      final old = taskOf(_feedA, 'g1');
      final oldPath = '${dir.path}/${nameOf(_feedA, e)}';
      await manager.cancel(_feedA, 'g1');
      await manager.enqueue(p, e);
      File(oldPath).writeAsBytesSync([]);
      downloader.emit(DownloaderUpdate(old, DownloaderStatus.complete));
      await manager.idle;
      expect((await manager.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });
  });

  group('crash consistency', () {
    Future<List<DownloadRow>> rowsNow() => db.select(db.downloads).get();

    test(
      'cancel and delete record the intent before touching the transfer',
      () async {
        await manager.start();
        final a = _episode('a1');
        final b = _episode('b1');
        final c = _episode('c1');
        final d = _episode('d1');
        await manager.enqueue(_podcast(_feedA, [a, c, d]), a);
        await manager.enqueue(_podcast(_feedA, [a, c, d]), c);
        await manager.enqueue(_podcast(_feedA, [a, c, d]), d);
        await manager.enqueue(_podcast(_feedB, [b]), b);
        final seen = <String, List<String>>{};
        downloader.onCancel = (task) async {
          seen[task] = [for (final r in await rowsNow()) r.guid];
        };

        final ta = taskOf(_feedA, 'a1');
        final tc = taskOf(_feedA, 'c1');
        final td = taskOf(_feedA, 'd1');
        final tb = taskOf(_feedB, 'b1');
        await manager.cancel(_feedA, 'a1');
        expect(seen[ta], isNot(contains('a1')), reason: 'cancel');
        await manager.delete(_feedA, 'c1');
        expect(seen[tc], isNot(contains('c1')), reason: 'delete');
        await manager.deletePodcast(_feedB);
        expect(seen[tb], isNot(contains('b1')), reason: 'deletePodcast');
        await manager.deleteAll();
        expect(seen[td], isNot(contains('d1')), reason: 'deleteAll');
      },
    );

    test('startup finishes an interrupted cancel', () async {
      await manager.start();
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final task = taskOf(_feedA, 'g1');
      final partial = File('${dir.path}/${nameOf(_feedA, e)}')
        ..writeAsBytesSync([1]);
      // The row was removed; the process died before cancelling.
      await db.delete(db.downloads).go();

      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(downloader.canceled, [task]);
      expect(downloader.forgotten, contains(task));
      expect(partial.existsSync(), isFalse);
    });

    test('startup finishes an interrupted delete', () async {
      await manager.start();
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      final file = fileOf(_feedA, e);
      expect(file.existsSync(), isTrue);
      await db.delete(db.downloads).go();

      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(file.existsSync(), isFalse);
    });

    test(
      'startup completes cleanup after an interrupted unsubscribe',
      () async {
        await manager.start();
        final done = _episode('g1');
        final pending = _episode('g2');
        final other = _episode('h1');
        final p = _podcast(_feedA, [done, pending]);
        await manager.enqueue(p, done);
        await manager.enqueue(p, pending);
        await manager.enqueue(_podcast(_feedB, [other]), other);
        await downloader.complete(taskOf(_feedA, 'g1'));
        await downloader.complete(taskOf(_feedB, 'h1'));
        await manager.idle;
        final doneFile = fileOf(_feedA, done);
        final pendingTask = taskOf(_feedA, 'g2');
        final keptFile = fileOf(_feedB, other);
        // The tombstone was written; the process died before the cleanup.
        await (db.update(db.podcasts)
              ..where((t) => t.feedUrl.equals(_feedA.toString())))
            .write(const PodcastsCompanion(removed: Value(true)));

        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(await fresh.get(_feedA, 'g1'), isNull);
        expect(await fresh.get(_feedA, 'g2'), isNull);
        expect(doneFile.existsSync(), isFalse);
        expect(downloader.canceled, contains(pendingTask));
        expect(await fresh.get(_feedB, 'h1'), isNotNull);
        expect(keptFile.existsSync(), isTrue);
      },
    );

    test(
      'downloads of a podcast that is not in the library are removed',
      () async {
        await manager.start();
        final e = _episode('g1');
        final stranger = Uri.parse('https://nowhere.example.com/feed');
        await manager.enqueue(_podcast(stranger, [e]), e);
        await downloader.complete(taskOf(stranger, 'g1'));
        await manager.idle;
        final file = fileOf(stranger, e);

        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(await fresh.get(stranger, 'g1'), isNull);
        expect(file.existsSync(), isFalse);
      },
    );

    test(
      'start-up removes only tombstoned feeds and feeds with no podcast row',
      () async {
        await manager.start();
        final feedC = Uri.parse('https://c.example.com/feed');
        final feedD = Uri.parse('https://d.example.com/feed');
        await storePodcast(feedC, removed: true); // unsubscribed
        // feedD has no podcast row; _feedA and _feedB are subscribed.
        final eps = {
          _feedA: _episode('a'),
          _feedB: _episode('b'),
          feedC: _episode('c'),
          feedD: _episode('d'),
        };
        for (final entry in eps.entries) {
          await manager.enqueue(
            _podcast(entry.key, [entry.value]),
            entry.value,
          );
          await downloader.complete(taskOf(entry.key, entry.value.guid));
        }
        await manager.idle;
        final pending = _episode('p');
        await manager.enqueue(_podcast(_feedA, [pending]), pending);

        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(
          (await fresh.get(_feedA, 'a'))!.status,
          DownloadStatus.downloaded,
        );
        expect(
          (await fresh.get(_feedB, 'b'))!.status,
          DownloadStatus.downloaded,
        );
        expect(await fresh.get(feedC, 'c'), isNull);
        expect(await fresh.get(feedD, 'd'), isNull);
        expect(await fresh.get(_feedA, 'p'), isNotNull);
      },
    );

    test('a resubscribed podcast keeps its downloads', () async {
      await manager.start();
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(taskOf(_feedA, 'g1'));
      await manager.idle;
      await (db.update(db.podcasts)
            ..where((t) => t.feedUrl.equals(_feedA.toString())))
          .write(const PodcastsCompanion(removed: Value(false)));
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(
        (await fresh.get(_feedA, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });
  });

  group('file names are validated before any unlink', () {
    late File secret;

    Future<void> insertRow(String localPath, String state) => db
        .into(db.downloads)
        .insert(
          DownloadsCompanion.insert(
            feedUrl: _feedA.toString(),
            guid: 'bad',
            localPath: localPath,
            state: state,
            createdAt: now,
          ),
        );

    setUp(() {
      secret = File('${dir.parent.path}/secret_${dir.path.hashCode}.mp3')
        ..writeAsBytesSync([1, 2, 3]);
      addTearDown(() {
        if (secret.existsSync()) secret.deleteSync();
      });
    });

    for (final state in ['downloaded', 'queued', 'failed']) {
      test(
        'delete of a $state row with a path that escapes keeps the file',
        () async {
          await insertRow('../${secret.uri.pathSegments.last}', state);
          await manager.start();
          // Reconcile already dropped the row; a second one proves delete too.
          await insertRow(
            '../${secret.uri.pathSegments.last}',
            state,
          ).catchError((_) {});
          await manager.delete(_feedA, 'bad');
          expect(await manager.get(_feedA, 'bad'), isNull);
          expect(secret.existsSync(), isTrue);
        },
      );
    }

    test('an absolute path is never unlinked', () async {
      await insertRow(secret.path, 'downloaded');
      expect(await manager.localPath(_feedA, 'bad'), isNull);
      await manager.delete(_feedA, 'bad');
      expect(secret.existsSync(), isTrue);
      expect(await manager.get(_feedA, 'bad'), isNull);
    });

    test(
      'a name that is not ours is never unlinked by cancel either',
      () async {
        await insertRow('plain.mp3', 'queued');
        final foreign = File('${dir.path}/plain.mp3')..writeAsBytesSync([1]);
        await manager.cancel(_feedA, 'bad');
        expect(await manager.get(_feedA, 'bad'), isNull);
        expect(foreign.existsSync(), isTrue);
      },
    );

    test(
      'startup drops rows with a bad name and leaves foreign files',
      () async {
        await insertRow('../${secret.uri.pathSegments.last}', 'downloaded');
        final notes = File('${dir.path}/notes.txt')..writeAsStringSync('hi');
        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(await fresh.get(_feedA, 'bad'), isNull);
        expect(secret.existsSync(), isTrue);
        expect(notes.existsSync(), isTrue);
      },
    );
  });

  group('start-up never adopts a destination file of an unfinished row', () {
    for (final state in [DownloadStatus.queued, DownloadStatus.downloading]) {
      test('a ${state.name} row with a file and no live task downloads again', () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        if (state == DownloadStatus.downloading) {
          downloader.running(
            taskOf(_feedA, 'g1'),
            progress: .5,
            expectedBytes: 99,
          );
        }
        await manager.idle;
        final oldName = nameOf(_feedA, e);
        // A truncated copy (e.g. an interrupted move) sits at the destination.
        final file = File('${dir.path}/$oldName')..writeAsBytesSync([1, 2, 3]);
        downloader.known.clear(); // the engine lost its task
        final requests = downloader.requests.length;

        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();

        final d = await fresh.get(_feedA, 'g1');
        expect(d!.status, DownloadStatus.queued, reason: 'not adopted');
        expect(d.bytes, 0);
        expect(downloader.requests, hasLength(requests + 1));
        final stored = await db.select(db.downloads).getSingle();
        expect(stored.localPath, isNot(oldName), reason: 'a fresh attempt');
        expect(stored.localPath, downloader.requests.last.fileName);
        expect(await fresh.localPath(_feedA, 'g1'), isNull);
        // Kept in case a completion of the old attempt follows, and recorded
        // in the row so that a relaunch still knows it.
        expect(file.existsSync(), isTrue);
        expect(stored.replacedPath, oldName);
        final next = build();
        addTearDown(next.dispose);
        await next.start();
        expect(file.existsSync(), isTrue, reason: 'the row still claims it');
      });
    }

    test(
      'an unfinished row whose episode is not stored is dropped with its file',
      () async {
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e);
        await db.delete(db.episodes).go(); // no longer stored
        final file = File('${dir.path}/${nameOf(_feedA, e)}')
          ..writeAsBytesSync([1, 2, 3]);
        downloader.known.clear();
        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(await fresh.get(_feedA, 'g1'), isNull);
        expect(file.existsSync(), isFalse);
      },
    );

    test(
      'a retry rotates the attempt and removes the old destination file',
      () async {
        await manager.start();
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final oldName = nameOf(_feedA, e);
        downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
        await manager.idle;
        final file = File('${dir.path}/$oldName')..writeAsBytesSync([1, 2, 3]);
        await manager.retry(_feedA, 'g1');
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
        expect(downloader.requests.last.fileName, isNot(oldName));
        expect(file.existsSync(), isFalse);
      },
    );

    test('the unlink of the old file is ownership-checked', () async {
      final e = _episode('g1');
      final y = _episode('y');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e, y]), y);
      await manager.start();
      await downloader.complete(taskOf(_feedA, 'y'));
      await manager.idle;
      final yFile = File('${dir.path}/${nameOf(_feedA, y)}');
      // A corrupt unfinished row points at y's file.
      await db
          .into(db.downloads)
          .insert(
            DownloadsCompanion.insert(
              feedUrl: _feedA.toString(),
              guid: 'g1',
              localPath: yFile.uri.pathSegments.last,
              state: 'queued',
              createdAt: now,
            ),
          );
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(yFile.existsSync(), isTrue);
      expect((await fresh.get(_feedA, 'y'))!.status, DownloadStatus.downloaded);
    });
  });

  group('delete all is atomic', () {
    Future<List<DownloadRow>> rowsNow() => db.select(db.downloads).get();

    test(
      'delete all persists the whole selection before native cancel',
      () async {
        await manager.start();
        final eps = [for (var i = 0; i < 4; i++) _episode('g$i')];
        for (final e in eps) {
          await manager.enqueue(_podcast(_feedA, eps), e);
        }
        final seen = <int>[];
        downloader.onCancel = (task) async =>
            seen.add((await rowsNow()).length);

        await manager.deleteAll();

        expect(seen, hasLength(4));
        expect(
          seen,
          everyElement(0),
          reason: 'every row was gone at the first cancel',
        );
      },
    );

    test(
      'deleting a podcast persists all its rows before native cancel',
      () async {
        await manager.start();
        final eps = [for (var i = 0; i < 3; i++) _episode('g$i')];
        for (final e in eps) {
          await manager.enqueue(_podcast(_feedA, eps), e);
        }
        final other = _episode('h1');
        await manager.enqueue(_podcast(_feedB, [other]), other);
        final seen = <int>[];
        downloader.onCancel = (task) async => seen.add(
          (await rowsNow()).where((r) => r.feedUrl == _feedA.toString()).length,
        );
        await manager.deletePodcast(_feedA);
        expect(seen, everyElement(0));
        expect(await manager.get(_feedB, 'h1'), isNotNull);
      },
    );

    test('startup finishes an interrupted delete all', () async {
      await manager.start();
      final eps = [for (var i = 0; i < 3; i++) _episode('g$i')];
      for (final e in eps) {
        await manager.enqueue(_podcast(_feedA, eps), e);
      }
      await downloader.complete(taskOf(_feedA, 'g0'));
      await manager.idle;
      final tasks = [taskOf(_feedA, 'g1'), taskOf(_feedA, 'g2')];
      final files = [for (final e in eps) fileOf(_feedA, e)];
      files[1].writeAsBytesSync([1]);
      // All rows were removed; the process died before any cancel or unlink.
      await db.delete(db.downloads).go();

      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(downloader.canceled, unorderedEquals(tasks));
      expect(dir.listSync(), isEmpty);
    });
  });

  group('a file is unlinked only by the download that owns it', () {
    Future<void> insertRow(String guid, String localPath, String state) => db
        .into(db.downloads)
        .insert(
          DownloadsCompanion.insert(
            feedUrl: _feedA.toString(),
            guid: guid,
            localPath: localPath,
            state: state,
            createdAt: now,
          ),
        );

    late Episode y;
    late File yFile;

    setUp(() async {
      await manager.start();
      y = _episode('y');
      await manager.enqueue(_podcast(_feedA, [y]), y);
      await downloader.complete(taskOf(_feedA, 'y'));
      await manager.idle;
      yFile = fileOf(_feedA, y);
    });

    for (final state in ['downloaded', 'queued', 'failed']) {
      test(
        'a corrupt $state row pointing at another episode keeps that file',
        () async {
          await insertRow('x', yFile.uri.pathSegments.last, state);
          await manager.delete(_feedA, 'x');
          expect(await manager.get(_feedA, 'x'), isNull);
          expect(yFile.existsSync(), isTrue);
          expect(
            (await manager.get(_feedA, 'y'))!.status,
            DownloadStatus.downloaded,
          );
        },
      );
    }

    test('cancel and a failure report do not unlink it either', () async {
      await insertRow('x', yFile.uri.pathSegments.last, 'queued');
      await manager.cancel(_feedA, 'x');
      expect(yFile.existsSync(), isTrue);
      await insertRow('x', yFile.uri.pathSegments.last, 'queued');
      downloader.fail(taskOf(_feedA, 'y'), DownloadFailure.network);
      await manager.idle;
      expect(yFile.existsSync(), isTrue);
    });

    test('such a row never hands out the file for playback', () async {
      await insertRow('x', yFile.uri.pathSegments.last, 'downloaded');
      expect(await manager.localPath(_feedA, 'x'), isNull);
      expect(await manager.get(_feedA, 'x'), isNull, reason: 'dropped');
      expect(yFile.existsSync(), isTrue);
    });

    test('startup drops it and keeps the real owner\'s file', () async {
      await insertRow('x', yFile.uri.pathSegments.last, 'downloaded');
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(await fresh.get(_feedA, 'x'), isNull);
      expect(yFile.existsSync(), isTrue);
      expect((await fresh.get(_feedA, 'y'))!.status, DownloadStatus.downloaded);
    });

    test(
      'a file that a row claims is never swept as a stale attempt',
      () async {
        final stale = taskIdOfFileName(yFile.uri.pathSegments.last);
        downloader.emit(DownloaderUpdate(stale, DownloaderStatus.failed));
        await manager.idle;
        expect(yFile.existsSync(), isTrue);
      },
    );
  });

  group('recovery keeps the original request', () {
    Future<DriftDownloadManager> restarted() async {
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      return fresh;
    }

    test('recovery preserves a lost request\'s Wi-Fi policy', () async {
      final e = _episode('g1');
      final f = _episode('g2');
      await storeEpisode(_feedA, e);
      await storeEpisode(_feedA, f);
      final p = _podcast(_feedA, [e, f]);
      // g1 was requested for Wi-Fi only, g2 with mobile data allowed.
      await manager.enqueue(p, e);
      await settings.setAllowMobileData(true);
      await manager.enqueue(p, f);
      expect(requestOf(_feedA, 'g1').requiresWifi, isTrue);
      expect(requestOf(_feedA, 'g2').requiresWifi, isFalse);
      // The setting is flipped, and the engine loses both tasks.
      await settings.setAllowMobileData(false);
      downloader.known.clear();
      final requests = downloader.requests.length;

      await restarted();

      expect(downloader.requests, hasLength(requests + 2));
      final recovered = {
        for (final r in downloader.requests.skip(requests))
          r.taskId.substring(0, 32): r.requiresWifi,
      };
      expect(recovered[downloadKeyHash(_feedA, 'g1')], isTrue);
      expect(
        recovered[downloadKeyHash(_feedA, 'g2')],
        isFalse,
        reason: 'g2 keeps the mobile data it was requested with',
      );
    });

    test('the other way round: Wi-Fi only stays Wi-Fi only after allowing mobile data', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await settings.setAllowMobileData(true);
      downloader.known.clear();
      await restarted();
      expect(downloader.requests.last.requiresWifi, isTrue);
    });

    test(
      'a recovered attempt keeps the policy through further recoveries',
      () async {
        await settings.setAllowMobileData(true);
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        await settings.setAllowMobileData(false);
        for (var i = 0; i < 3; i++) {
          downloader.known.clear();
          await restarted();
          expect(downloader.requests.last.requiresWifi, isFalse);
        }
      },
    );

    test('a user-initiated retry uses the current setting', () async {
      await manager.start();
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      expect(downloader.requests.last.requiresWifi, isTrue);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await settings.setAllowMobileData(true);
      await manager.retry(_feedA, 'g1');
      expect(downloader.requests.last.requiresWifi, isFalse);
    });

    test(
      'a restart forgets the engine\'s record of the lost attempt',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final lost = taskOf(_feedA, 'g1');
        downloader.known.clear();
        await restarted();
        expect(downloader.forgotten, contains(lost));
        expect(downloader.canceled, isNot(contains(taskOf(_feedA, 'g1'))));
      },
    );
  });

  group('a short destination is not downloaded on complete', () {
    Future<EpisodeDownload?> completeWith(
      Episode e, {
      required int bytes,
      int? expected,
    }) async {
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      if (expected != null) {
        downloader.running(id, progress: .5, expectedBytes: expected);
      }
      await downloader.complete(id, bytes: bytes);
      return row(_feedA, 'g1');
    }

    test('fewer bytes than the enclosure length fails as incomplete', () async {
      final e = _episode('g1', length: 1000);
      final d = await completeWith(e, bytes: 600);
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
      expect(d.bytes, 0);
      expect(
        File('${dir.path}/${nameOf(_feedA, e)}').existsSync(),
        isFalse,
        reason: 'the short file is unlinked',
      );
      expect(downloader.forgotten, isNotEmpty);
    });

    test('fewer bytes than the size the engine reported fails too', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(e, bytes: 400, expected: 1000);
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
    });

    test('the engine\'s size wins over a wrong enclosure length', () async {
      final e = _episode('g1', length: 5000);
      final d = await completeWith(e, bytes: 1000, expected: 1000);
      expect(d!.status, DownloadStatus.downloaded);
    });

    test('exactly the expected size is downloaded', () async {
      final e = _episode('g1', length: 1000);
      final d = await completeWith(e, bytes: 1000);
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 1000);
    });

    test('more than the expected size is accepted', () async {
      final e = _episode('g1', length: 1000);
      final d = await completeWith(e, bytes: 1200);
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 1200);
    });

    test('an unknown total is accepted', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(e, bytes: 7);
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 7);
    });

    test('a zero or negative declared length counts as unknown', () async {
      final e = _episode('g1', length: 0);
      final d = await completeWith(e, bytes: 7);
      expect(d!.status, DownloadStatus.downloaded);
    });

    test('a retry after the short file starts a fresh attempt', () async {
      final e = _episode('g1', length: 1000);
      await storeEpisode(_feedA, e);
      await completeWith(e, bytes: 600);
      final old = taskOf(_feedA, 'g1');
      await manager.retry(_feedA, 'g1');
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
      expect(taskOf(_feedA, 'g1'), isNot(old));
    });
  });

  group('a completion during start-up keeps the copy', () {
    test(
      'completion during a stale startup snapshot keeps the original copy',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final id = taskOf(_feedA, 'g1');
        final file = File('${dir.path}/${nameOf(_feedA, e)}')
          ..writeAsBytesSync(List.filled(1000, 1));
        // The snapshot was taken before the task finished (it looks killed),
        // but the engine's fresh record says it completed.
        downloader.snapshotOverride = [];
        downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
        final requests = downloader.requests.length;

        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();

        final d = await fresh.get(_feedA, 'g1');
        expect(d!.status, DownloadStatus.downloaded);
        expect(d.bytes, 1000);
        expect(file.existsSync(), isTrue);
        expect(downloader.requests, hasLength(requests), reason: 'no restart');
        expect(await fresh.localPath(_feedA, 'g1'), file.path);
      },
    );

    test(
      'a completion that fails the checks is not adopted that way',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final id = taskOf(_feedA, 'g1');
        File('${dir.path}/${nameOf(_feedA, e)}').writeAsBytesSync([1, 2, 3]);
        downloader.snapshotOverride = [];
        downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect((await fresh.get(_feedA, 'g1'))!.status, DownloadStatus.failed);
      },
    );

    test('a completion that arrives after recovery started is kept', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final old = taskOf(_feedA, 'g1');
      final oldName = nameOf(_feedA, e);
      // The task looks lost and nothing says otherwise yet; its file lands
      // while recovery goes on.
      downloader.known.clear();
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      final replacement = taskOf(_feedA, 'g1');
      expect(replacement, isNot(old), reason: 'recovery started a new attempt');
      final oldFile = File('${dir.path}/$oldName')
        ..writeAsBytesSync(List.filled(1000, 1));

      downloader.emit(DownloaderUpdate(old, DownloaderStatus.complete));
      await fresh.idle;

      final d = await fresh.get(_feedA, 'g1');
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 1000);
      expect(oldFile.existsSync(), isTrue);
      expect(await fresh.localPath(_feedA, 'g1'), oldFile.path);
      expect(downloader.canceled, contains(replacement));
      expect(
        File('${dir.path}/${requestOf(_feedA, 'g1').fileName}').existsSync(),
        isFalse,
      );
    });

    test('recovery does not unlink the old destination', () async {
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final oldFile = File('${dir.path}/${nameOf(_feedA, e)}')
        ..writeAsBytesSync(List.filled(1000, 1));
      downloader.known.clear();
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(oldFile.existsSync(), isTrue, reason: 'a completion may follow');
      expect((await fresh.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });

    test(
      'a late completion that is short is deleted and recovery goes on',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final old = taskOf(_feedA, 'g1');
        final oldPath = '${dir.path}/${nameOf(_feedA, e)}';
        downloader.known.clear();
        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        final replacement = taskOf(_feedA, 'g1');
        expect(replacement, isNot(old));
        final oldFile = File(oldPath)..writeAsBytesSync(List.filled(600, 1));

        downloader.emit(DownloaderUpdate(old, DownloaderStatus.complete));
        await fresh.idle;

        expect(oldFile.existsSync(), isFalse, reason: 'short: not a copy');
        expect((await fresh.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
        expect(downloader.canceled, isNot(contains(replacement)));
      },
    );

    test(
      'a late failure of the replaced attempt removes only its file',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final old = taskOf(_feedA, 'g1');
        final oldPath = '${dir.path}/${nameOf(_feedA, e)}';
        downloader.known.clear();
        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        File(oldPath).writeAsBytesSync([1, 2, 3]);
        downloader.fail(old, DownloadFailure.network);
        await fresh.idle;
        expect(File(oldPath).existsSync(), isFalse);
        expect((await fresh.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
      },
    );

    test(
      'the sweep of the same start-up keeps the old file for a while',
      () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final oldPath = '${dir.path}/${nameOf(_feedA, e)}';
        File(oldPath).writeAsBytesSync(List.filled(1000, 1));
        downloader.known.clear();
        final fresh = build();
        addTearDown(fresh.dispose);
        await fresh.start();
        expect(File(oldPath).existsSync(), isTrue);
      },
    );
  });

  group('an empty or partial response is not downloaded', () {
    Future<EpisodeDownload?> completeWith(
      Episode e, {
      required int bytes,
      int? httpStatus,
      String? contentRange,
    }) async {
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(
        taskOf(_feedA, 'g1'),
        bytes: bytes,
        httpStatus: httpStatus,
        contentRange: contentRange,
      );
      return row(_feedA, 'g1');
    }

    Future<void> expectRejected(EpisodeDownload? d, Episode e) async {
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
      expect(File('${dir.path}/${nameOf(_feedA, e)}').existsSync(), isFalse);
    }

    test(
      'an empty destination is not downloaded with an unknown total',
      () async {
        final e = _episode('g1', length: null);
        await expectRejected(await completeWith(e, bytes: 0), e);
      },
    );

    test('an empty destination is not downloaded with a known total', () async {
      final e = _episode('g1', length: 1000);
      await expectRejected(await completeWith(e, bytes: 0), e);
    });

    test('a 206 response containing only a slice is not downloaded', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(
        e,
        bytes: 100,
        httpStatus: 206,
        contentRange: 'bytes 0-99/1000',
      );
      await expectRejected(d, e);
    });

    test('a 206 without a Content-Range is not downloaded', () async {
      final e = _episode('g1', length: null);
      await expectRejected(
        await completeWith(e, bytes: 100, httpStatus: 206),
        e,
      );
    });

    test('a 206 with an unknown resource size is not downloaded', () async {
      final e = _episode('g1', length: null);
      await expectRejected(
        await completeWith(
          e,
          bytes: 100,
          httpStatus: 206,
          contentRange: 'bytes 0-99/*',
        ),
        e,
      );
    });

    test(
      'a resumed download whose file holds the whole resource is accepted',
      () async {
        final e = _episode('g1', length: null);
        final d = await completeWith(
          e,
          bytes: 1000,
          httpStatus: 206,
          contentRange: 'bytes 400-999/1000',
        );
        expect(d!.status, DownloadStatus.downloaded);
        expect(d.bytes, 1000);
      },
    );

    test('a normal 200 with the matching length downloads', () async {
      final e = _episode('g1', length: 1000);
      final d = await completeWith(e, bytes: 1000, httpStatus: 200);
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 1000);
    });

    test('no response information at all still downloads', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(e, bytes: 5);
      expect(d!.status, DownloadStatus.downloaded);
    });
  });

  group('the replaced attempt is persisted', () {
    late Episode e;
    late String oldId;
    late String oldName;

    /// Sets up a row whose first attempt is lost, then launches recovery.
    Future<DriftDownloadManager> launch() async {
      final m = build();
      addTearDown(m.dispose);
      await m.start();
      return m;
    }

    Future<DownloadRow> stored() => db.select(db.downloads).getSingle();

    setUp(() async {
      e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      oldId = taskOf(_feedA, 'g1');
      oldName = nameOf(_feedA, e);
      downloader.known.clear(); // the engine lost the first attempt
    });

    test(
      'recovery stores the replaced attempt and its expected total',
      () async {
        await launch();
        final row = await stored();
        expect(row.localPath, isNot(oldName));
        expect(row.replacedPath, oldName);
        expect(row.replacedTotal, 1000);
      },
    );

    test(
      'a replayed completion survives a second launch during recovery',
      () async {
        await launch(); // launch 1: A replaced by B
        final b = taskOf(_feedA, 'g1');
        final fileA = File('${dir.path}/$oldName')
          ..writeAsBytesSync(List.filled(1000, 1));
        // Launch 2: the engine still has B, and replays A's completion.
        downloader.known[oldId] = DownloaderUpdate(
          oldId,
          DownloaderStatus.complete,
        );
        final second = await launch();

        final d = await second.get(_feedA, 'g1');
        expect(d!.status, DownloadStatus.downloaded);
        expect(d.bytes, 1000);
        expect(fileA.existsSync(), isTrue);
        expect(await second.localPath(_feedA, 'g1'), fileA.path);
        expect(downloader.canceled, contains(b));
        expect((await stored()).replacedPath, isNull);
      },
    );

    test('and a live completion at the second launch is kept too', () async {
      await launch();
      final b = taskOf(_feedA, 'g1');
      final fileA = File('${dir.path}/$oldName')
        ..writeAsBytesSync(List.filled(1000, 1));
      final second = await launch();
      expect(fileA.existsSync(), isTrue, reason: 'the sweep keeps it');
      downloader.emit(DownloaderUpdate(oldId, DownloaderStatus.complete));
      await second.idle;
      expect(
        (await second.get(_feedA, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
      expect(await second.localPath(_feedA, 'g1'), fileA.path);
      expect(downloader.canceled, contains(b));
    });

    test(
      'the replaced fields survive a relaunch and the sweep keeps the file',
      () async {
        await launch();
        final fileA = File('${dir.path}/$oldName')..writeAsBytesSync([1, 2, 3]);
        await launch();
        await launch();
        expect((await stored()).replacedPath, oldName);
        expect(fileA.existsSync(), isTrue);
      },
    );

    test('A is validated against its own saved total, not B\'s', () async {
      final m = await launch();
      final b = taskOf(_feedA, 'g1');
      // B's progress overwrites the row's total.
      downloader.running(b, progress: .1, expectedBytes: 5000);
      await m.idle;
      expect((await stored()).total, 5000);
      expect((await stored()).replacedTotal, 1000);
      final fileA = File('${dir.path}/$oldName')
        ..writeAsBytesSync(List.filled(1000, 1));
      downloader.emit(DownloaderUpdate(oldId, DownloaderStatus.complete));
      await m.idle;
      expect((await m.get(_feedA, 'g1'))!.status, DownloadStatus.downloaded);
      expect(fileA.existsSync(), isTrue);
    });

    test('A shorter than its saved total is unlinked, B continues', () async {
      final m = await launch();
      final fileA = File('${dir.path}/$oldName')
        ..writeAsBytesSync(List.filled(600, 1));
      downloader.emit(DownloaderUpdate(oldId, DownloaderStatus.complete));
      await m.idle;
      expect(fileA.existsSync(), isFalse);
      expect((await m.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
      final row = await stored();
      expect(row.replacedPath, isNull);
      expect(row.replacedTotal, isNull);
    });

    test(
      'B completing first removes A\'s file and clears the fields',
      () async {
        final m = await launch();
        final b = taskOf(_feedA, 'g1');
        final bName = requestOf(_feedA, 'g1').fileName;
        final fileA = File('${dir.path}/$oldName')..writeAsBytesSync([1, 2, 3]);
        await downloader.complete(b, bytes: 1000);
        await m.idle;
        final row = await stored();
        expect(row.state, 'downloaded');
        expect(row.localPath, bName);
        expect(row.replacedPath, isNull);
        expect(row.replacedTotal, isNull);
        expect(fileA.existsSync(), isFalse);
        expect(File('${dir.path}/$bName').existsSync(), isTrue);
      },
    );

    test('a late A after B completed does not replace B', () async {
      final m = await launch();
      await downloader.complete(taskOf(_feedA, 'g1'), bytes: 1000);
      await m.idle;
      final bName = (await stored()).localPath;
      final fileA = File('${dir.path}/$oldName')
        ..writeAsBytesSync(List.filled(1000, 1));
      downloader.emit(DownloaderUpdate(oldId, DownloaderStatus.complete));
      await m.idle;
      expect((await stored()).localPath, bName);
      expect(fileA.existsSync(), isFalse);
    });

    test('a failure or cancel of A unlinks A and clears the fields', () async {
      for (final status in [
        DownloaderStatus.failed,
        DownloaderStatus.canceled,
      ]) {
        await db.delete(db.downloads).go();
        for (final f in dir.listSync()) {
          f.deleteSync();
        }
        final e2 = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e2]), e2);
        final a = taskOf(_feedA, 'g1');
        final aName = nameOf(_feedA, e2);
        downloader.known.clear();
        final m = await launch();
        final fileA = File('${dir.path}/$aName')..writeAsBytesSync([1]);
        downloader.emit(DownloaderUpdate(a, status));
        await m.idle;
        expect(fileA.existsSync(), isFalse, reason: '$status');
        expect((await stored()).replacedPath, isNull, reason: '$status');
        expect((await m.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
      }
    });

    test(
      'A still reported as running after all is cancelled and cleared',
      () async {
        final m = await launch();
        final b = taskOf(_feedA, 'g1');
        downloader.running(oldId, progress: .5, expectedBytes: 1000);
        await m.idle;
        expect(downloader.canceled, contains(oldId));
        expect(downloader.canceled, isNot(contains(b)));
        expect((await stored()).replacedPath, isNull);
      },
    );

    test('a second recovery keeps the newest replaced attempt only', () async {
      await launch(); // A -> B
      final bName = requestOf(_feedA, 'g1').fileName;
      final fileA = File('${dir.path}/$oldName')..writeAsBytesSync([1]);
      downloader.known.clear(); // B is lost too
      await launch(); // B -> C
      final row = await stored();
      expect(row.replacedPath, bName);
      expect(fileA.existsSync(), isFalse, reason: 'A had its chance');
    });

    test(
      'deleting the download unlinks the replaced attempt\'s file too',
      () async {
        final m = await launch();
        final fileA = File('${dir.path}/$oldName')..writeAsBytesSync([1]);
        await m.delete(_feedA, 'g1');
        expect(fileA.existsSync(), isFalse);
        expect(await m.get(_feedA, 'g1'), isNull);
      },
    );

    test('a replaced name that is not owned is cleared at start-up', () async {
      await launch();
      final foreign = File(
        '${dir.path}/${downloadKeyHash(_feedB, 'x')}-00000000.mp3',
      )..writeAsBytesSync([1]);
      await (db.update(db.downloads)).write(
        DownloadsCompanion(replacedPath: Value(foreign.uri.pathSegments.last)),
      );
      await launch();
      expect((await stored()).replacedPath, isNull);
      expect(foreign.existsSync(), isFalse, reason: 'unclaimed: the sweep');
    });
  });

  group('live updates win over records during start-up', () {
    test('a lossy startup record cannot hide a live 206 slice', () async {
      final e = _episode('g1', length: null);
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      final file = File('${dir.path}/${nameOf(_feedA, e)}')
        ..writeAsBytesSync(List.filled(100, 1));
      // While the snapshot is read the engine delivers the live completion (a
      // 206 slice); its stored record has no HTTP metadata and says complete.
      var fired = false;
      downloader.onTasks = () async {
        if (fired) return;
        fired = true;
        downloader.emit(
          DownloaderUpdate(
            id,
            DownloaderStatus.complete,
            progress: 1,
            httpStatus: 206,
            contentRange: 'bytes 0-99/1000',
          ),
        );
        downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
      };

      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();

      final d = await fresh.get(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
      expect(file.existsSync(), isFalse);
    });

    test('a live update received before the snapshot wins too', () async {
      final e = _episode('g1', length: null);
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      File('${dir.path}/${nameOf(_feedA, e)}')
          .writeAsBytesSync(List.filled(100, 1));
      downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
      downloader.onStart = () async {
        downloader.emit(
          DownloaderUpdate(
            id,
            DownloaderStatus.complete,
            httpStatus: 206,
            contentRange: 'bytes 0-99/1000',
          ),
        );
        downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
      };
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(
        (await fresh.get(_feedA, 'g1'))!.failure,
        DownloadFailure.incomplete,
      );
    });

    test('a record alone completes with what is known', () async {
      final e = _episode('g1', length: null);
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      File('${dir.path}/${nameOf(_feedA, e)}')
          .writeAsBytesSync(List.filled(100, 1));
      downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      // No live update: non-empty and the total is unknown, so it is accepted
      // (a 206 slice cannot be detected from a record alone).
      expect(
        (await fresh.get(_feedA, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('a record alone is still checked against a known total', () async {
      final e = _episode('g1', length: 1000);
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      File('${dir.path}/${nameOf(_feedA, e)}')
          .writeAsBytesSync(List.filled(100, 1));
      downloader.known[id] = DownloaderUpdate(id, DownloaderStatus.complete);
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      expect(
        (await fresh.get(_feedA, 'g1'))!.failure,
        DownloadFailure.incomplete,
      );
    });

    test('the latest live update of a task wins', () async {
      final e = _episode('g1', length: null);
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      downloader.onStart = () async {
        downloader.running(id, progress: .2, expectedBytes: 1000);
        downloader.running(id, progress: .6, expectedBytes: 1000);
      };
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      final d = await fresh.get(_feedA, 'g1');
      expect(d!.status, DownloadStatus.downloading);
      expect(d.bytes, 600);
    });

    test('updates after start-up are applied one by one as before', () async {
      final e = _episode('g1', length: null);
      await storeEpisode(_feedA, e);
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      downloader.running(id, progress: .3, expectedBytes: 1000);
      await fresh.idle;
      expect((await fresh.get(_feedA, 'g1'))!.bytes, 300);
      await downloader.complete(id, bytes: 1000);
      await fresh.idle;
      expect(
        (await fresh.get(_feedA, 'g1'))!.status,
        DownloadStatus.downloaded,
      );
    });
  });

  group('strict Content-Range for a 206 completion', () {
    Future<EpisodeDownload?> completeWith({
      required int bytes,
      String? contentRange,
    }) async {
      final e = _episode('g1', length: null);
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await downloader.complete(
        taskOf(_feedA, 'g1'),
        bytes: bytes,
        httpStatus: 206,
        contentRange: contentRange,
      );
      return row(_feedA, 'g1');
    }

    test(
      'an inverted Content-Range is rejected even when total matches',
      () async {
        final d = await completeWith(
          bytes: 100,
          contentRange: 'bytes 99-0/100',
        );
        expect(d!.status, DownloadStatus.failed);
        expect(d.failure, DownloadFailure.incomplete);
      },
    );

    for (final bad in [
      'bytes 0-100/100', // end beyond the resource
      'bytes 0-98/100', // end short of the resource
      'bytes 0-99/*',
      'bytes */100',
      'bytes a-b/100',
      'bytes -5-99/100',
      'bytes 0-99/100x',
      'items 0-99/100',
      'bytes 0-99',
      '',
      'bytes 0-99/0100x',
    ]) {
      test('rejects "$bad"', () async {
        final d = await completeWith(bytes: 100, contentRange: bad);
        expect(d!.status, DownloadStatus.failed, reason: bad);
      });
    }

    test(
      'accepts a range that starts at 0 and covers the whole file',
      () async {
        final d = await completeWith(
          bytes: 100,
          contentRange: 'bytes 0-99/100',
        );
        expect(d!.status, DownloadStatus.downloaded);
      },
    );

    test(
      'accepts a resumed download whose file holds the whole resource',
      () async {
        final d = await completeWith(
          bytes: 100,
          contentRange: 'bytes 40-99/100',
        );
        expect(d!.status, DownloadStatus.downloaded);
      },
    );

    test(
      'rejects a resumed range when the file is shorter than the resource',
      () async {
        final d = await completeWith(
          bytes: 60,
          contentRange: 'bytes 40-99/100',
        );
        expect(d!.status, DownloadStatus.failed);
      },
    );
  });
}
