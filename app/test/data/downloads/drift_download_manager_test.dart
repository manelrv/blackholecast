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

  String taskOf(Uri feed, String guid) => downloadTaskId(feed, guid);
  String nameOf(Uri feed, Episode e) =>
      downloadFileName(feed, e.guid, e.enclosure.url, e.enclosure.mimeType);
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

  setUp(() async {
    now = DateTime.utc(2026, 5, 1, 10);
    db = AppDatabase(NativeDatabase.memory());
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
      e = _episode('g1');
      task = taskOf(_feedA, 'g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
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
      final e2 = _episode('g2');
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
      expect(downloader.requests.last.taskId, taskOf(_feedA, 'g1'));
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
      'a task the engine holds back on Wi-Fi only shows as paused',
      () async {
        final e = _episode('g1');
        await manager.start();
        await manager.enqueue(_podcast(_feedA, [e]), e);
        downloader.enqueued(taskOf(_feedA, 'g1'));
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.paused);

        // It starts by itself when Wi-Fi is back.
        downloader.running(
          taskOf(_feedA, 'g1'),
          progress: 0.1,
          expectedBytes: 10,
        );
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloading);
      },
    );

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

    test('allowing mobile data restarts waiting downloads at once', () async {
      final e = _episode('g1');
      final done = _episode('g2');
      await storeEpisode(_feedA, e);
      await storeEpisode(_feedA, done);
      final p = _podcast(_feedA, [e, done]);
      await manager.start();
      await manager.enqueue(p, e);
      await manager.enqueue(p, done);
      await downloader.complete(taskOf(_feedA, 'g2'));
      downloader.enqueued(taskOf(_feedA, 'g1'));
      await manager.idle;
      final before = downloader.requests.length;

      await setMobile(true);

      expect(downloader.canceled, [taskOf(_feedA, 'g1')]);
      expect(downloader.requests.length, before + 1);
      expect(downloader.requests.last.taskId, taskOf(_feedA, 'g1'));
      expect(downloader.requests.last.requiresWifi, isFalse);
      expect((await manager.get(_feedA, 'g1'))!.status, DownloadStatus.queued);
      expect(
        (await manager.get(_feedA, 'g2'))!.status,
        DownloadStatus.downloaded,
      );
    });

    test('turning mobile data off requires Wi-Fi again', () async {
      await settings.setAllowMobileData(true);
      final e = _episode('g1');
      await storeEpisode(_feedA, e);
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.running(taskOf(_feedA, 'g1'), progress: .2, expectedBytes: 10);
      await manager.idle;
      await setMobile(false);
      expect(downloader.requests.last.requiresWifi, isTrue);
      expect(downloader.requests, hasLength(2));
    });

    test('other setting changes restart nothing', () async {
      final e = _episode('g1');
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      await settings.setSpeed(1.5);
      await settings.setDeleteAfterPlayed(false);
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
      final orphan = File('${dir.path}/orphan.mp3')..writeAsBytesSync([1]);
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
      final e = _episode('g1');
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
}
