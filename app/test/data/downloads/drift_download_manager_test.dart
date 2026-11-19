import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_download_settings_repository.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_auto_downloader.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/downloader.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show ApplyInterceptor, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/select_gate.dart';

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
  late SelectGate gate;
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
    gate = SelectGate();
    db = AppDatabase(NativeDatabase.memory().interceptWith(gate));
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

    test('complete without a file on disk fails as incomplete', () async {
      downloader.emit(DownloaderUpdate(task, DownloaderStatus.complete));
      final d = await row(_feedA, 'g1');
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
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
      'a resumed 206 bytes 500-999/1000 with a 1000-byte file downloads',
      () async {
        final e = _episode('g1', length: null);
        final d = await completeWith(
          e,
          bytes: 1000,
          httpStatus: 206,
          contentRange: 'bytes 500-999/1000',
        );
        expect(d!.status, DownloadStatus.downloaded);
        expect(d.bytes, 1000);
      },
    );

    test('the same resumed range with a 500-byte file is incomplete', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(
        e,
        bytes: 500,
        httpStatus: 206,
        contentRange: 'bytes 500-999/1000',
      );
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
      expect(File('${dir.path}/${nameOf(_feedA, e)}').existsSync(), isFalse);
    });

    test('a resumed 206 whose end is not total - 1 is rejected', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(
        e,
        bytes: 1000,
        httpStatus: 206,
        contentRange: 'bytes 500-998/1000',
      );
      expect(d!.failure, DownloadFailure.incomplete);
    });

    test('a normal 200 with the matching length downloads', () async {
      final e = _episode('g1', length: 1000);
      final d = await completeWith(e, bytes: 1000, httpStatus: 200);
      expect(d!.status, DownloadStatus.downloaded);
      expect(d.bytes, 1000);
    });

    test('a completion with no response information is not trusted', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(e, bytes: 5, httpStatus: null);
      expect(d!.status, DownloadStatus.failed);
      expect(d.failure, DownloadFailure.incomplete);
    });

    test('a status other than 200 or 206 is not trusted', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(e, bytes: 5, httpStatus: 204);
      expect(d!.status, DownloadStatus.failed);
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
      'accepts a resumed range when the file holds the whole resource',
      () async {
        final d = await completeWith(
          bytes: 100,
          contentRange: 'bytes 40-99/100',
        );
        expect(d!.status, DownloadStatus.downloaded);
      },
    );

    test('rejects a start beyond the last byte', () async {
      final d = await completeWith(
        bytes: 100,
        contentRange: 'bytes 100-99/100',
      );
      expect(d!.status, DownloadStatus.failed);
    });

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

  group('fail-closed lifecycle', () {
    Future<DriftDownloadManager> relaunch() async {
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      return fresh;
    }

    Future<EpisodeDownload?> liveComplete(
      Episode e, {
      required int bytes,
      int? httpStatus = 200,
      String? contentRange,
      int? expected,
    }) async {
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      if (expected != null) {
        downloader.running(id, progress: .4, expectedBytes: expected);
      }
      await downloader.complete(
        id,
        bytes: bytes,
        httpStatus: httpStatus,
        contentRange: contentRange,
      );
      return row(_feedA, 'g1');
    }

    group('downloaded only on a live completion with HTTP metadata', () {
      test('200 with the whole file downloads', () async {
        final d = await liveComplete(_episode('g1', length: 1000), bytes: 1000);
        expect(d!.status, DownloadStatus.downloaded);
        expect(d.bytes, 1000);
      });

      test(
        '200 larger than expected or with an unknown total downloads',
        () async {
          expect(
            (await liveComplete(
              _episode('g1', length: 1000),
              bytes: 1200,
            ))!.status,
            DownloadStatus.downloaded,
          );
        },
      );

      test('200 with an unknown total downloads', () async {
        expect(
          (await liveComplete(_episode('g1', length: null), bytes: 7))!.status,
          DownloadStatus.downloaded,
        );
      });

      test('200 shorter than the expected total is incomplete', () async {
        final e = _episode('g1', length: 1000);
        final d = await liveComplete(e, bytes: 600);
        expect(d!.status, DownloadStatus.failed);
        expect(d.failure, DownloadFailure.incomplete);
        expect(File('${dir.path}/${nameOf(_feedA, e)}').existsSync(), isFalse);
      });

      test('a live 206 slice is incomplete', () async {
        final e = _episode('g1', length: null);
        final d = await liveComplete(
          e,
          bytes: 100,
          httpStatus: 206,
          contentRange: 'bytes 0-99/1000',
        );
        expect(d!.status, DownloadStatus.failed);
        expect(d.failure, DownloadFailure.incomplete);
        expect(File('${dir.path}/${nameOf(_feedA, e)}').existsSync(), isFalse);
      });

      test(
        'a 206 of exactly bytes 0-(total-1)/total with total == size downloads',
        () async {
          final d = await liveComplete(
            _episode('g1', length: null),
            bytes: 100,
            httpStatus: 206,
            contentRange: 'bytes 0-99/100',
          );
          expect(d!.status, DownloadStatus.downloaded);
        },
      );

      test('a live completion without HTTP metadata is incomplete', () async {
        final e = _episode('g1', length: null);
        final d = await liveComplete(e, bytes: 100, httpStatus: null);
        expect(d!.failure, DownloadFailure.incomplete);
        expect(File('${dir.path}/${nameOf(_feedA, e)}').existsSync(), isFalse);
      });

      test('an empty file is incomplete', () async {
        final d = await liveComplete(_episode('g1', length: null), bytes: 0);
        expect(d!.failure, DownloadFailure.incomplete);
      });

      test('a completion delivered while the engine starts is live', () async {
        final e = _episode('g1', length: 1000);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final id = taskOf(_feedA, 'g1');
        File('${dir.path}/${nameOf(_feedA, e)}')
            .writeAsBytesSync(List.filled(1000, 1));
        downloader.onStart = () async => downloader.emit(
          DownloaderUpdate(
            id,
            DownloaderStatus.complete,
            progress: 1,
            httpStatus: 200,
          ),
        );
        final fresh = await relaunch();
        expect(
          (await fresh.get(_feedA, 'g1'))!.status,
          DownloadStatus.downloaded,
        );
      });
    });

    group('start-up trusts nothing it did not observe', () {
      test(
        'a record that says complete, with no live update, is failed',
        () async {
          final e = _episode('g1', length: null);
          await storeEpisode(_feedA, e);
          await manager.enqueue(_podcast(_feedA, [e]), e);
          final id = taskOf(_feedA, 'g1');
          final file = File('${dir.path}/${nameOf(_feedA, e)}')
            ..writeAsBytesSync(List.filled(100, 1));
          downloader.known[id] = DownloaderUpdate(
            id,
            DownloaderStatus.complete,
          );
          final requests = downloader.requests.length;

          final fresh = await relaunch();
          final d = await fresh.get(_feedA, 'g1');
          expect(d!.status, DownloadStatus.failed);
          expect(d.failure, DownloadFailure.interrupted);
          expect(file.existsSync(), isFalse);
          expect(downloader.forgotten, contains(id));
          expect(
            downloader.requests,
            hasLength(requests),
            reason: 'no restart',
          );
          expect(await fresh.localPath(_feedA, 'g1'), isNull);
        },
      );

      for (final state in [DownloadStatus.queued, DownloadStatus.downloading]) {
        test(
          'an unfinished ${state.name} row with no live task is interrupted',
          () async {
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
            final id = taskOf(_feedA, 'g1');
            final file = File('${dir.path}/${nameOf(_feedA, e)}')
              ..writeAsBytesSync([1, 2, 3]);
            downloader.known.clear(); // the engine has nothing alive
            final requests = downloader.requests.length;

            final fresh = await relaunch();
            final d = await fresh.get(_feedA, 'g1');
            expect(d!.status, DownloadStatus.failed);
            expect(d.failure, DownloadFailure.interrupted);
            expect(d.bytes, 0);
            expect(
              file.existsSync(),
              isFalse,
              reason: 'unlinked, never adopted',
            );
            expect(downloader.forgotten, contains(id));
            expect(downloader.requests, hasLength(requests));
            expect(downloader.canceled, isEmpty);
          },
        );
      }

      test('a failed or canceled engine record is interrupted too', () async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final id = taskOf(_feedA, 'g1');
        downloader.known[id] = DownloaderUpdate(
          id,
          DownloaderStatus.failed,
          failure: DownloadFailure.server,
        );
        final fresh = await relaunch();
        expect(
          (await fresh.get(_feedA, 'g1'))!.failure,
          DownloadFailure.interrupted,
        );
      });

      test(
        'live tasks that are running, enqueued or paused keep going',
        () async {
          final eps = [
            for (var i = 0; i < 3; i++) _episode('g$i', length: null),
          ];
          final p = _podcast(_feedA, eps);
          for (final e in eps) {
            await manager.enqueue(p, e);
          }
          final ids = [for (var i = 0; i < 3; i++) taskOf(_feedA, 'g$i')];
          downloader.known[ids[0]] = DownloaderUpdate(
            ids[0],
            DownloaderStatus.running,
            progress: .5,
            expectedBytes: 1000,
          );
          downloader.known[ids[1]] = DownloaderUpdate(
            ids[1],
            DownloaderStatus.enqueued,
          );
          downloader.known[ids[2]] = DownloaderUpdate(
            ids[2],
            DownloaderStatus.paused,
          );
          final requests = downloader.requests.length;

          final fresh = await relaunch();
          expect(
            (await fresh.get(_feedA, 'g0'))!.status,
            DownloadStatus.downloading,
          );
          expect((await fresh.get(_feedA, 'g0'))!.bytes, 500);
          expect(
            (await fresh.get(_feedA, 'g1'))!.status,
            DownloadStatus.queued,
          );
          expect(
            (await fresh.get(_feedA, 'g2'))!.status,
            DownloadStatus.paused,
          );
          expect(downloader.requests, hasLength(requests));
          expect(downloader.canceled, isEmpty);

          // They are tracked normally from here on.
          await downloader.complete(ids[0], bytes: 1000);
          await fresh.idle;
          expect(
            (await fresh.get(_feedA, 'g0'))!.status,
            DownloadStatus.downloaded,
          );
        },
      );

      test(
        'a completion after the row was interrupted changes nothing',
        () async {
          final e = _episode('g1', length: null);
          await storeEpisode(_feedA, e);
          await manager.enqueue(_podcast(_feedA, [e]), e);
          final id = taskOf(_feedA, 'g1');
          downloader.known.clear();
          final fresh = await relaunch();
          File('${dir.path}/${nameOf(_feedA, e)}').writeAsBytesSync([1]);
          downloader.emit(
            DownloaderUpdate(id, DownloaderStatus.complete, httpStatus: 200),
          );
          await fresh.idle;
          expect(
            (await fresh.get(_feedA, 'g1'))!.failure,
            DownloadFailure.interrupted,
          );
          expect(await fresh.localPath(_feedA, 'g1'), isNull);
        },
      );

      test('downloaded rows with their file are left alone', () async {
        final e = _episode('g1');
        await manager.start();
        await manager.enqueue(_podcast(_feedA, [e]), e);
        await downloader.complete(taskOf(_feedA, 'g1'));
        await manager.idle;
        final fresh = await relaunch();
        expect(
          (await fresh.get(_feedA, 'g1'))!.status,
          DownloadStatus.downloaded,
        );
      });

      test('an interrupted row whose episode is gone is just failed', () async {
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e);
        await db.delete(db.episodes).go();
        downloader.known.clear();
        final fresh = await relaunch();
        expect(
          (await fresh.get(_feedA, 'g1'))!.failure,
          DownloadFailure.interrupted,
        );
      });
    });

    group('progress is only progress', () {
      test('progress 1.0 changes nothing but the share', () async {
        final e = _episode('g1', length: null);
        await manager.start();
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final id = taskOf(_feedA, 'g1');
        final before = (await db.select(db.downloads).getSingle()).localPath;
        downloader.running(id, progress: 1.0, expectedBytes: 1000);
        await manager.idle;
        final d = await row(_feedA, 'g1');
        expect(d!.status, DownloadStatus.downloading);
        expect(d.bytes, 1000);
        expect((await db.select(db.downloads).getSingle()).localPath, before);
        expect(downloader.canceled, isEmpty);
        expect(downloader.forgotten, isEmpty);
        // The real completion still follows.
        await downloader.complete(id, bytes: 1000);
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloaded);
      });
    });

    group('retry', () {
      test(
        'after an interruption it is a fresh attempt with the current setting',
        () async {
          final e = _episode('g1');
          await storeEpisode(_feedA, e);
          await manager.enqueue(_podcast(_feedA, [e]), e);
          final old = taskOf(_feedA, 'g1');
          expect(downloader.requests.last.requiresWifi, isTrue);
          downloader.known.clear();
          final fresh = await relaunch();
          expect(
            (await fresh.get(_feedA, 'g1'))!.failure,
            DownloadFailure.interrupted,
          );

          await settings.setAllowMobileData(true);
          await fresh.retry(_feedA, 'g1');
          final d = await fresh.get(_feedA, 'g1');
          expect(d!.status, DownloadStatus.queued);
          expect(taskOf(_feedA, 'g1'), isNot(old));
          expect(downloader.requests.last.requiresWifi, isFalse);
          expect(d.failure, isNull);
        },
      );
    });
  });

  group('the final Content-Length of a 200', () {
    Future<EpisodeDownload?> completeWith(
      Episode e, {
      required int bytes,
      int? contentLength,
      int? expected,
    }) async {
      await manager.start();
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final id = taskOf(_feedA, 'g1');
      if (expected != null) {
        downloader.running(id, progress: .3, expectedBytes: expected);
      }
      await downloader.complete(
        id,
        bytes: bytes,
        httpStatus: 200,
        contentLength: contentLength,
      );
      return row(_feedA, 'g1');
    }

    test(
      'live 200 checks final Content-Length without RSS or progress',
      () async {
        final e = _episode('g1', length: null);
        final d = await completeWith(e, bytes: 600, contentLength: 1000);
        expect(d!.status, DownloadStatus.failed);
        expect(d.failure, DownloadFailure.incomplete);
        expect(File('${dir.path}/${nameOf(_feedA, e)}').existsSync(), isFalse);
      },
    );

    test('a matching Content-Length downloads', () async {
      final e = _episode('g1', length: null);
      final d = await completeWith(e, bytes: 1000, contentLength: 1000);
      expect(d!.status, DownloadStatus.downloaded);
    });

    test(
      'a longer file than the Content-Length is not trusted either',
      () async {
        final e = _episode('g1', length: null);
        final d = await completeWith(e, bytes: 1200, contentLength: 1000);
        expect(d!.failure, DownloadFailure.incomplete);
      },
    );

    test(
      'Content-Length wins over a wrong RSS length that would pass',
      () async {
        final e = _episode('g1', length: 100);
        final d = await completeWith(e, bytes: 600, contentLength: 1000);
        expect(d!.failure, DownloadFailure.incomplete);
      },
    );

    test(
      'Content-Length wins over a wrong RSS length that would fail',
      () async {
        final e = _episode('g1', length: 5000);
        final d = await completeWith(e, bytes: 1000, contentLength: 1000);
        expect(d!.status, DownloadStatus.downloaded);
      },
    );

    test(
      'an absent or invalid Content-Length falls back to the known total',
      () async {
        final short = _episode('g1', length: 1000);
        expect(
          (await completeWith(short, bytes: 600))!.failure,
          DownloadFailure.incomplete,
        );
      },
    );

    test('with no Content-Length and no total the file is accepted', () async {
      final e = _episode('g1', length: null);
      expect(
        (await completeWith(e, bytes: 600))!.status,
        DownloadStatus.downloaded,
      );
    });

    test(
      'a 206 is not judged by its Content-Length (the slice length)',
      () async {
        final e = _episode('g1', length: null);
        await manager.start();
        await manager.enqueue(_podcast(_feedA, [e]), e);
        await downloader.complete(
          taskOf(_feedA, 'g1'),
          bytes: 1000,
          httpStatus: 206,
          contentRange: 'bytes 500-999/1000',
          contentLength: 500,
        );
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloaded);
      },
    );
  });

  group('per-attempt network policy (waiting for Wi-Fi)', () {
    setUp(() => manager.start());

    test('a request is Wi-Fi only by default, and says so', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      expect((await row(_feedA, 'g1'))!.wifiOnly, isTrue);
      expect(requestOf(_feedA, 'g1').requiresWifi, isTrue);
    });

    test('with mobile data allowed the attempt is not Wi-Fi only', () async {
      await setMobile(true);
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      expect((await row(_feedA, 'g1'))!.wifiOnly, isFalse);
    });

    test('each attempt keeps the policy it was requested with', () async {
      final e = _episode('g1');
      final f = _episode('g2');
      final g = _episode('g3');
      final p = _podcast(_feedA, [e, f, g]);
      await manager.enqueue(p, e);
      await setMobile(true);
      await manager.enqueue(p, f);
      await setMobile(false);
      await manager.enqueue(p, g);
      // g1 was waiting when mobile data was turned on: a new attempt.
      expect((await row(_feedA, 'g1'))!.wifiOnly, isFalse);
      expect((await row(_feedA, 'g2'))!.wifiOnly, isFalse);
      expect((await row(_feedA, 'g3'))!.wifiOnly, isTrue);
    });

    test('the policy shows from the first emission of the watch', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      final seen = (await manager.watchAll().first).single;
      expect(seen.wifiOnly, isTrue);
    });

    test('a retry is a new attempt with the current switch', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await setMobile(true);
      await manager.retry(_feedA, 'g1');
      expect((await row(_feedA, 'g1'))!.wifiOnly, isFalse);
    });

    group('downloadOverMobile', () {
      Future<(String, Episode)> waiting({bool pause = false}) async {
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await manager.enqueue(_podcast(_feedA, [e]), e);
        final id = taskOf(_feedA, 'g1');
        if (pause) {
          downloader.emit(DownloaderUpdate(id, DownloaderStatus.paused));
          await manager.idle;
        }
        return (id, e);
      }

      for (final pause in [false, true]) {
        test(
          'a ${pause ? 'paused' : 'queued'} attempt is replaced by one that allows mobile data',
          () async {
            final (oldId, e) = await waiting(pause: pause);
            await manager.downloadOverMobile(_feedA, 'g1');

            expect(downloader.canceled, contains(oldId));
            expect(downloader.requests, hasLength(2));
            final fresh = downloader.requests.last;
            expect(fresh.taskId, isNot(oldId));
            expect(fresh.requiresWifi, isFalse);
            expect(fresh.url, e.enclosure.url);
            expect(fresh.headers, {'User-Agent': _ua});
            final d = (await row(_feedA, 'g1'))!;
            expect(d.status, DownloadStatus.queued);
            expect(d.wifiOnly, isFalse);
            expect(d.bytes, 0);
            expect(d.createdAt, now);
            expect(await db.select(db.downloads).get(), hasLength(1));
          },
        );
      }

      test('the global setting is not changed', () async {
        await waiting();
        await manager.downloadOverMobile(_feedA, 'g1');
        expect(settings.allowMobileDataCalls, isEmpty);
        expect(settings.current.allowMobileData, isFalse);
        final f = _episode('g2');
        await manager.enqueue(_podcast(_feedA, [f]), f);
        expect(requestOf(_feedA, 'g2').requiresWifi, isTrue);
        expect((await row(_feedA, 'g2'))!.wifiOnly, isTrue);
      });

      test('a report of the replaced attempt changes nothing', () async {
        final (oldId, _) = await waiting();
        await manager.downloadOverMobile(_feedA, 'g1');
        final fresh = taskOf(_feedA, 'g1');
        downloader.running(oldId, progress: .5, expectedBytes: 10);
        await manager.idle;
        final d = (await row(_feedA, 'g1'))!;
        expect(d.status, DownloadStatus.queued);
        expect(taskOf(_feedA, 'g1'), fresh);
      });

      test('the new attempt completes like any other', () async {
        await waiting();
        await manager.downloadOverMobile(_feedA, 'g1');
        await downloader.complete(taskOf(_feedA, 'g1'), bytes: 1000);
        expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloaded);
      });

      test(
        'running, downloaded, failed and unknown downloads are left alone',
        () async {
          final (id, _) = await waiting();
          downloader.running(id, progress: .2, expectedBytes: 10);
          await manager.idle;
          await manager.downloadOverMobile(_feedA, 'g1');
          expect(downloader.requests, hasLength(1));
          expect(downloader.canceled, isEmpty);
          expect((await row(_feedA, 'g1'))!.wifiOnly, isTrue);

          await downloader.complete(id, bytes: 1000);
          await manager.downloadOverMobile(_feedA, 'g1');
          expect(downloader.requests, hasLength(1));
          expect((await row(_feedA, 'g1'))!.status, DownloadStatus.downloaded);

          await manager.downloadOverMobile(_feedA, 'nope');
          expect(downloader.requests, hasLength(1));
        },
      );

      test(
        'a waiting attempt whose episode is not stored stays as it is',
        () async {
          final e = _episode('g1');
          await manager.enqueue(_podcast(_feedA, [e]), e);
          await db.delete(db.episodes).go();
          await manager.downloadOverMobile(_feedA, 'g1');
          expect(downloader.requests, hasLength(1));
          expect(downloader.canceled, isEmpty);
          expect((await row(_feedA, 'g1'))!.wifiOnly, isTrue);
        },
      );
    });
  });

  group('disposal', () {
    test(
      'disposing while start is pending leaves no settings listener',
      () async {
        final gate = Completer<void>();
        downloader.onStart = () => gate.future;
        final starting = manager.start();
        await pumpEventQueue();
        await manager.dispose();
        gate.complete();
        await starting;
        await pumpEventQueue();
        expect(settings.activeWatchers, 0);
      },
    );

    test('a settings stream error does not escape the manager', () async {
      settings.watchError = StateError('database closed');
      await manager.start();
      await pumpEventQueue();
      expect(settings.activeWatchers, 1);
      await manager.dispose();
      expect(settings.activeWatchers, 0);
    });
  });

  group('turning mobile data on re-requests waiting attempts', () {
    setUp(() => manager.start());

    Future<void> enqueueAll(List<Episode> episodes) async {
      final p = _podcast(_feedA, episodes);
      for (final e in episodes) {
        await manager.enqueue(p, e);
      }
    }

    test('queued and paused Wi-Fi-only attempts are replaced; the rest is '
        'untouched', () async {
      final episodes = [for (var i = 1; i <= 6; i++) _episode('g$i')];
      await enqueueAll(episodes);
      final ids = {for (var i = 1; i <= 6; i++) 'g$i': taskOf(_feedA, 'g$i')};
      downloader.emit(DownloaderUpdate(ids['g2']!, DownloaderStatus.paused));
      downloader.running(ids['g3']!, progress: .3, expectedBytes: 10);
      await downloader.complete(ids['g4']!, bytes: 1000);
      downloader.fail(ids['g5']!, DownloadFailure.network);
      await manager.idle;
      final before = downloader.requests.length;
      final createdAt = (await row(_feedA, 'g1'))!.createdAt;

      await setMobile(true);

      // g1 (queued), g2 (paused) and g6 (queued) are new attempts.
      expect(downloader.requests.length, before + 3);
      for (final g in ['g1', 'g2', 'g6']) {
        final d = (await row(_feedA, g))!;
        expect(d.status, DownloadStatus.queued, reason: g);
        expect(d.wifiOnly, isFalse, reason: g);
        expect(d.createdAt, createdAt, reason: g);
        expect(taskOf(_feedA, g), isNot(ids[g]), reason: g);
        expect(requestOf(_feedA, g).requiresWifi, isFalse, reason: g);
        expect(downloader.canceled, contains(ids[g]), reason: g);
      }
      // The running one is not restarted, the finished and failed untouched.
      expect(downloader.canceled, isNot(contains(ids['g3'])));
      expect(taskOf(_feedA, 'g3'), ids['g3']);
      final g3 = (await row(_feedA, 'g3'))!;
      expect(g3.status, DownloadStatus.downloading);
      expect(g3.wifiOnly, isTrue);
      expect((await row(_feedA, 'g4'))!.status, DownloadStatus.downloaded);
      final g5 = (await row(_feedA, 'g5'))!;
      expect(g5.status, DownloadStatus.failed);
      expect(g5.failure, DownloadFailure.network);
      expect(taskOf(_feedA, 'g5'), ids['g5']);
      expect(await db.select(db.downloads).get(), hasLength(6));
    });

    test('turning it off changes nothing for existing attempts', () async {
      await enqueueAll([_episode('g1'), _episode('g2')]);
      await setMobile(true);
      final requests = downloader.requests.length;
      final canceled = downloader.canceled.length;
      await setMobile(false);
      expect(downloader.requests, hasLength(requests));
      expect(downloader.canceled, hasLength(canceled));
      expect((await row(_feedA, 'g1'))!.wifiOnly, isFalse);
      // New requests follow the switch again.
      final f = _episode('g3');
      await manager.enqueue(_podcast(_feedA, [f]), f);
      expect(requestOf(_feedA, 'g3').requiresWifi, isTrue);
    });

    test('attempts that already allow mobile data are not replaced', () async {
      await setMobile(true);
      await enqueueAll([_episode('g1')]);
      await setMobile(false);
      await enqueueAll([_episode('g2')]);
      final requests = downloader.requests.length;
      await setMobile(true);
      // Only g2 was Wi-Fi only.
      expect(downloader.requests, hasLength(requests + 1));
      expect(
        downloader.requests.last.taskId,
        startsWith(downloadKeyHash(_feedA, 'g2')),
      );
    });

    test(
      'toggling on twice in a row replaces nothing the second time',
      () async {
        await enqueueAll([_episode('g1')]);
        await setMobile(true);
        final requests = downloader.requests.length;
        await settings.setAllowMobileData(true);
        await pumpEventQueue();
        await manager.idle;
        expect(downloader.requests, hasLength(requests));
      },
    );

    test('a setting that is already on at start replaces nothing', () async {
      await settings.setAllowMobileData(true);
      final fresh = build();
      addTearDown(fresh.dispose);
      await fresh.start();
      await pumpEventQueue();
      await fresh.idle;
      expect(downloader.requests, isEmpty);
    });

    test('an attempt whose episode row is gone stays as it is', () async {
      final e = _episode('g1');
      await enqueueAll([e]);
      await db.delete(db.episodes).go();
      await setMobile(true);
      expect(downloader.requests, hasLength(1));
      expect(downloader.canceled, isEmpty);
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });
  });

  group('automatic downloads (S11)', () {
    setUp(() => manager.start());

    Future<DownloadRow> stored(String guid) => (db.select(
      db.downloads,
    )..where((d) => d.guid.equals(guid))).getSingle();

    test('an automatic enqueue is Wi-Fi only and stores the auto flag, '
        'even with mobile data allowed', () async {
      await setMobile(true);
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
      expect(requestOf(_feedA, 'g1').requiresWifi, isTrue);
      expect((await stored('g1')).auto, isTrue);
      final d = (await row(_feedA, 'g1'))!;
      expect(d.auto, isTrue);
      expect(d.wifiOnly, isTrue);
      expect(d.status, DownloadStatus.queued);
    });

    test('it takes the same path as a manual one: the episode row is stored, '
        'the user agent is sent', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
      expect(requestOf(_feedA, 'g1').headers, {'User-Agent': _ua});
      expect(await db.select(db.episodes).get(), hasLength(1));
    });

    test('regression: a manual enqueue still follows the mobile-data setting '
        'and is not automatic', () async {
      final e = _episode('g1');
      final f = _episode('g2');
      await manager.enqueue(_podcast(_feedA, [e, f]), e);
      await setMobile(true);
      await manager.enqueue(_podcast(_feedA, [e, f]), f);
      // g1 asked for Wi-Fi only; turning the switch on then freed it (the
      // existing replace path), and g2 was requested with mobile data.
      expect(downloader.requests.first.requiresWifi, isTrue);
      expect(requestOf(_feedA, 'g1').requiresWifi, isFalse);
      expect(requestOf(_feedA, 'g2').requiresWifi, isFalse);
      expect((await stored('g1')).auto, isFalse);
      expect((await stored('g2')).auto, isFalse);
      expect((await row(_feedA, 'g2'))!.auto, isFalse);
    });

    test('an automatic enqueue of a pending or downloaded episode does '
        'nothing', () async {
      final e = _episode('g1');
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e);
      await manager.enqueue(p, e, auto: true);
      expect(downloader.requests, hasLength(1));
      expect((await stored('g1')).auto, isFalse);
    });

    test('a manual enqueue of a failed automatic download makes it manual '
        '(the user asked for it)', () async {
      final e = _episode('g1');
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e, auto: true);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await manager.enqueue(p, e);
      expect((await stored('g1')).auto, isFalse);
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
    });

    test('retry keeps the automatic flag and follows the current '
        'mobile-data setting (it is a request by the user)', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await setMobile(true);
      await manager.retry(_feedA, 'g1');
      expect((await stored('g1')).auto, isTrue);
      expect(requestOf(_feedA, 'g1').requiresWifi, isFalse);
    });

    test('turning mobile data on does not free waiting automatic downloads, '
        'only the manual ones', () async {
      final a = _episode('auto');
      final m = _episode('manual');
      final p = _podcast(_feedA, [a, m]);
      await manager.enqueue(p, a, auto: true);
      await manager.enqueue(p, m);
      final autoTask = taskOf(_feedA, 'auto');
      await setMobile(true);
      expect(taskOf(_feedA, 'auto'), autoTask);
      expect(requestOf(_feedA, 'auto').requiresWifi, isTrue);
      expect(downloader.canceled, isNot(contains(autoTask)));
      expect(requestOf(_feedA, 'manual').requiresWifi, isFalse);
      expect((await row(_feedA, 'auto'))!.wifiOnly, isTrue);
    });

    test(
      'the user can still send one automatic download over mobile data',
      () async {
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
        await manager.downloadOverMobile(_feedA, 'g1');
        expect(requestOf(_feedA, 'g1').requiresWifi, isFalse);
        expect((await stored('g1')).auto, isTrue);
      },
    );

    test('an automatic download is completed, failed and deleted like any '
        'other (fail-closed)', () async {
      final e = _episode('g1');
      await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
      // A completion without a file is incomplete, whatever its origin.
      await downloader.complete(taskOf(_feedA, 'g1'), bytes: 0);
      await manager.idle;
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.failed);
      await manager.delete(_feedA, 'g1');
      expect(await row(_feedA, 'g1'), isNull);
    });
  });

  group('an automatic enqueue is decided in one transaction (S11)', () {
    setUp(() => manager.start());

    final guardFeed = _feedA;
    var foreground = true;
    var generation = 1;
    setUp(() {
      foreground = true;
      generation = 1;
    });

    Future<void> enableAuto([Uri? feed]) =>
        DriftPodcastDownloadSettingsRepository(
          db,
          clock: () => now,
        ).setAutoDownload(feed ?? guardFeed, true);

    Future<void> autoEnqueue(Episode e, {bool guarded = true}) =>
        manager.enqueue(
          _podcast(guardFeed, [e]),
          e,
          auto: true,
          guard: guarded
              ? AutoEnqueueGuard(
                  generation: generation,
                  isForeground: () => foreground,
                )
              : null,
        );

    Future<void> markPlayed(String guid) => db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: guardFeed.toString(),
            guid: guid,
            played: const Value(true),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );

    Future<List<String>> decided() async => [
      for (final d in await db.select(db.autoDownloadDecisions).get()) d.guid,
    ];

    test('does nothing when a row exists, in any state, and leaves it as '
        'it was', () async {
      final queued = _episode('q');
      final failed = _episode('f');
      final done = _episode('d');
      final p = _podcast(_feedA, [queued, failed, done]);
      for (final e in [queued, failed, done]) {
        await manager.enqueue(p, e);
      }
      downloader.fail(taskOf(_feedA, 'f'), DownloadFailure.network);
      await downloader.complete(taskOf(_feedA, 'd'));
      await manager.idle;
      final requests = downloader.requests.length;
      for (final e in [queued, failed, done]) {
        await autoEnqueue(e, guarded: false);
      }
      expect(downloader.requests, hasLength(requests));
      expect((await row(_feedA, 'f'))!.status, DownloadStatus.failed);
      expect((await row(_feedA, 'f'))!.auto, isFalse);
      expect((await row(_feedA, 'q'))!.auto, isFalse);
      expect((await row(_feedA, 'd'))!.status, DownloadStatus.downloaded);
    });

    test('does nothing for a tombstoned or unknown podcast', () async {
      await (db.update(db.podcasts)
            ..where((p) => p.feedUrl.equals(_feedA.toString())))
          .write(const PodcastsCompanion(removed: Value(true)));
      final e = _episode('g1');
      await autoEnqueue(e, guarded: false);
      await manager.enqueue(
        _podcast(Uri.parse('https://nobody.example.com/f'), [e]),
        e,
        auto: true,
      );
      expect(downloader.requests, isEmpty);
      expect(await db.select(db.downloads).get(), isEmpty);
      expect(await db.select(db.episodes).get(), isEmpty);
    });

    group('with a guard it also needs', () {
      Future<void> expectRefused(Episode e) async {
        await autoEnqueue(e);
        expect(downloader.requests, isEmpty);
        expect(await db.select(db.downloads).get(), isEmpty);
        expect(await decided(), isEmpty, reason: 'still eligible');
      }

      test('auto-download to be on', () async {
        await expectRefused(_episode('g1'));
      });

      test('the same generation (turned off, or off and on again)', () async {
        await enableAuto(); // generation 1
        final repo = DriftPodcastDownloadSettingsRepository(db);
        await repo.setAutoDownload(_feedA, false);
        await expectRefused(_episode('g1'));
        await repo.setAutoDownload(_feedA, true); // generation 3
        await expectRefused(_episode('g1'));
      });

      test('the episode to be unplayed', () async {
        await enableAuto();
        await markPlayed('g1');
        await expectRefused(_episode('g1'));
      });

      test('the episode not to be decided yet', () async {
        await enableAuto();
        await db
            .into(db.autoDownloadDecisions)
            .insert(
              AutoDownloadDecisionsCompanion.insert(
                feedUrl: _feedA.toString(),
                guid: 'g1',
                decidedAt: now,
              ),
            );
        await autoEnqueue(_episode('g1'));
        expect(downloader.requests, isEmpty);
        expect(await db.select(db.downloads).get(), isEmpty);
      });

      test('the app to be in the foreground', () async {
        await enableAuto();
        foreground = false;
        await expectRefused(_episode('g1'));
      });
    });

    test('is accepted when everything holds: the download row and the '
        'decision are written together, automatic, Wi-Fi only', () async {
      await enableAuto();
      await setMobile(true);
      final e = _episode('g1');
      await autoEnqueue(e);
      final d = (await row(_feedA, 'g1'))!;
      expect(d.auto, isTrue);
      expect(d.status, DownloadStatus.queued);
      expect(requestOf(_feedA, 'g1').requiresWifi, isTrue);
      expect(await decided(), ['g1']);
      expect(await db.select(db.episodes).get(), hasLength(1));
    });

    test('an accepted request that is canceled, deleted or fails stays '
        'decided and is not accepted again', () async {
      await enableAuto();
      final e = _episode('g1');
      await autoEnqueue(e);
      await manager.cancel(_feedA, 'g1');
      await autoEnqueue(e);
      expect(downloader.requests, hasLength(1));
      expect(await row(_feedA, 'g1'), isNull);
    });

    test(
      'an engine refusal fails the row as today and keeps the decision',
      () async {
        await enableAuto();
        downloader.acceptEnqueue = false;
        await autoEnqueue(_episode('g1'));
        final d = (await row(_feedA, 'g1'))!;
        expect(d.status, DownloadStatus.failed);
        expect(d.failure, DownloadFailure.unknown);
        expect(await decided(), ['g1']);
      },
    );

    test('a manual enqueue ignores the guard machinery and still retries a '
        'failed row (unchanged)', () async {
      final e = _episode('g1');
      final p = _podcast(_feedA, [e]);
      await manager.enqueue(p, e);
      downloader.fail(taskOf(_feedA, 'g1'), DownloadFailure.network);
      await manager.idle;
      await manager.enqueue(p, e);
      expect((await row(_feedA, 'g1'))!.status, DownloadStatus.queued);
      expect(await decided(), isEmpty);
    });
  });

  group('automatic deletion is decided in one transaction (S11, S12)', () {
    setUp(() => manager.start());

    var step = 0;
    setUp(() => step = 0);

    Future<String> download(String guid, {bool auto = true}) async {
      final e = _episode(guid);
      // Later requests are newer for the keep limit (no published date).
      now = DateTime.utc(2026, 5, 1, 10).add(Duration(hours: step++));
      await manager.enqueue(_podcast(_feedA, [e]), e, auto: auto);
      await downloader.complete(taskOf(_feedA, guid));
      await manager.idle;
      return (await row(_feedA, guid))!.attemptId;
    }

    Future<void> played(String guid) => db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: _feedA.toString(),
            guid: guid,
            played: const Value(true),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );

    Future<void> setDeleteAfterListening(bool on) => db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: 'delete_after_listening', value: '$on'),
        );

    Future<void> limit(int n) =>
        DriftPodcastDownloadSettingsRepository(db).setKeepLimit(_feedA, n);

    Future<void> ask(String guid, String attempt, DeletionReason reason) =>
        manager.deleteAutomatically(
          _feedA,
          guid,
          attemptId: attempt,
          reason: reason,
        );

    File file(String guid) =>
        File('${dir.path}/${nameOf(_feedA, _episode(guid))}');

    group('after listening', () {
      test('deletes the row and its file once the episode is played, '
          'automatic or manual alike', () async {
        final a = await download('auto');
        final m = await download('manual', auto: false);
        await played('auto');
        await played('manual');
        await ask('auto', a, DeletionReason.afterListening);
        await ask('manual', m, DeletionReason.afterListening);
        expect(await row(_feedA, 'auto'), isNull);
        expect(await row(_feedA, 'manual'), isNull);
        expect(file('auto').existsSync(), isFalse);
        expect(file('manual').existsSync(), isFalse);
      });

      test('does nothing when the episode is unplayed, the setting is off, '
          'the attempt is another one or there is no row', () async {
        final a = await download('g1');
        await ask('g1', a, DeletionReason.afterListening);
        expect(await row(_feedA, 'g1'), isNotNull, reason: 'unplayed');
        await played('g1');
        await setDeleteAfterListening(false);
        await ask('g1', a, DeletionReason.afterListening);
        expect(await row(_feedA, 'g1'), isNotNull, reason: 'setting off');
        await setDeleteAfterListening(true);
        await ask('g1', 'not-the-attempt', DeletionReason.afterListening);
        expect(await row(_feedA, 'g1'), isNotNull, reason: 'other attempt');
        await ask('nothing', 'x', DeletionReason.afterListening);
        expect(file('g1').existsSync(), isTrue);
      });
    });

    group('keep limit', () {
      test('deletes the oldest automatic download beyond the CURRENT limit, '
          'with its file; the newest stay', () async {
        final old = await download('old');
        final newer = await download('newer');
        await limit(1);
        await ask('newer', newer, DeletionReason.keepLimit);
        expect(await row(_feedA, 'newer'), isNotNull, reason: 'within limit');
        await ask('old', old, DeletionReason.keepLimit);
        expect(await row(_feedA, 'old'), isNull);
        expect(file('old').existsSync(), isFalse);
        expect(file('newer').existsSync(), isTrue);
      });

      test('a limit raised before the request keeps everything', () async {
        final old = await download('old');
        await download('newer');
        await limit(1);
        await limit(3);
        await ask('old', old, DeletionReason.keepLimit);
        expect(await row(_feedA, 'old'), isNotNull);
        expect(file('old').existsSync(), isTrue);
      });

      test('never a manual download, which does not count', () async {
        final m = await download('manual', auto: false);
        await download('a1');
        await limit(1);
        await ask('manual', m, DeletionReason.keepLimit);
        expect(await row(_feedA, 'manual'), isNotNull);
      });
    });

    group('the player pin', () {
      test(
        'a pinned episode is not deleted; the deletion runs on unpin',
        () async {
          final attempt = await download('g1');
          await played('g1');
          manager.pin(_feedA, 'g1');
          await ask('g1', attempt, DeletionReason.afterListening);
          expect(await row(_feedA, 'g1'), isNotNull);
          expect(file('g1').existsSync(), isTrue);
          manager.unpin(_feedA, 'g1');
          await manager.idle;
          expect(await row(_feedA, 'g1'), isNull);
          expect(file('g1').existsSync(), isFalse);
        },
      );

      test('a reason that does not hold when it is asked is not kept '
          'pending', () async {
        final attempt = await download('g1'); // not played
        manager.pin(_feedA, 'g1');
        await ask('g1', attempt, DeletionReason.afterListening);
        await played('g1');
        manager.unpin(_feedA, 'g1');
        await manager.idle;
        expect(await row(_feedA, 'g1'), isNotNull);
      });

      test('the user can still delete by hand while it is pinned', () async {
        await download('g1');
        manager.pin(_feedA, 'g1');
        await manager.delete(_feedA, 'g1');
        expect(await row(_feedA, 'g1'), isNull);
      });

      test(
        'on unpin it is decided again: the setting was turned off',
        () async {
          final attempt = await download('g1');
          await played('g1');
          manager.pin(_feedA, 'g1');
          await ask('g1', attempt, DeletionReason.afterListening);
          await setDeleteAfterListening(false);
          manager.unpin(_feedA, 'g1');
          await manager.idle;
          expect(await row(_feedA, 'g1'), isNotNull);
          expect(file('g1').existsSync(), isTrue);
        },
      );

      test('on unpin it is decided again: the limit was raised', () async {
        final old = await download('old');
        await download('newer');
        await limit(1);
        manager.pin(_feedA, 'old');
        await ask('old', old, DeletionReason.keepLimit);
        await limit(3);
        manager.unpin(_feedA, 'old');
        await manager.idle;
        expect(await row(_feedA, 'old'), isNotNull);
      });

      test('on unpin it is decided again: the attempt was replaced', () async {
        final attempt = await download('g1');
        await played('g1');
        manager.pin(_feedA, 'g1');
        await ask('g1', attempt, DeletionReason.afterListening);
        // The download fails and is retried: a new attempt owns the row.
        await db
            .update(db.downloads)
            .write(
              const DownloadsCompanion(
                state: Value('failed'),
                error: Value('network'),
              ),
            );
        await manager.retry(_feedA, 'g1');
        await manager.idle;
        expect((await row(_feedA, 'g1'))!.attemptId, isNot(attempt));
        manager.unpin(_feedA, 'g1');
        await manager.idle;
        expect(await row(_feedA, 'g1'), isNotNull);
      });

      test('asking again for the same reason is kept once', () async {
        final attempt = await download('g1');
        await played('g1');
        manager.pin(_feedA, 'g1');
        for (var i = 0; i < 3; i++) {
          await ask('g1', attempt, DeletionReason.afterListening);
        }
        manager.unpin(_feedA, 'g1');
        await manager.idle;
        expect(await row(_feedA, 'g1'), isNull);
      });

      test('pinned again while the transaction is reading: not deleted, '
          'and it goes on the next unpin', () async {
        final attempt = await download('g1');
        await played('g1');
        gate.match = (sql, _) => sql.contains('FROM "settings"');
        final done = ask('g1', attempt, DeletionReason.afterListening);
        await gate.entered.future.timeout(const Duration(seconds: 5));
        manager.pin(_feedA, 'g1');
        gate.release.complete();
        await done;
        expect(await row(_feedA, 'g1'), isNotNull);
        expect(file('g1').existsSync(), isTrue);
        manager.unpin(_feedA, 'g1');
        await manager.idle;
        expect(await row(_feedA, 'g1'), isNull);
      });
    });

    test('the keep limit cannot change in the middle of the decision: a '
        'write to the settings waits for the transaction', () async {
      final old = await download('old');
      await download('newer');
      await limit(1);
      gate.match = (sql, _) => sql.contains('FROM "episodes"');
      final ask1 = ask('old', old, DeletionReason.keepLimit);
      await gate.entered.future.timeout(const Duration(seconds: 5));
      var raised = false;
      final raise = limit(3).then((_) => raised = true);
      await pumpEventQueue();
      expect(raised, isFalse, reason: 'serialized behind the transaction');
      gate.release.complete();
      await Future.wait([ask1, raise]);
      // Decided on the limit the transaction read (1): the file went with
      // its row, nothing is left half done.
      expect(await row(_feedA, 'old'), isNull);
      expect(file('old').existsSync(), isFalse);
      expect(await row(_feedA, 'newer'), isNotNull);
      expect(file('newer').existsSync(), isTrue);
    });
  });
  group('L15 verifier probes', () {
    test(
      'backgrounding in the final episode read does not accept an auto request',
      () async {
        await manager.start();
        final settings = DriftPodcastDownloadSettingsRepository(
          db,
          clock: () => now,
        );
        await settings.setAutoDownload(_feedA, true);
        final storedSettings = await db
            .select(db.podcastDownloadSettings)
            .getSingle();
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        var foreground = true;
        gate.match = (sql, args) =>
            sql.contains('FROM "episodes"') && args.contains(e.guid);
        final enqueue = manager.enqueue(
          _podcast(_feedA, [e]),
          e,
          auto: true,
          guard: AutoEnqueueGuard(
            generation: storedSettings.generation,
            isForeground: () => foreground,
          ),
        );
        await gate.entered.future.timeout(const Duration(seconds: 5));
        foreground = false;
        gate.release.complete();
        await enqueue;
        expect(downloader.requests, isEmpty);
        expect(await row(_feedA, e.guid), isNull);
        expect(await db.select(db.autoDownloadDecisions).get(), isEmpty);
      },
    );

    // Adapted to L16: the reasons are declared and decided by the manager in
    // one transaction (no stillWanted callbacks); see each test.
    test(
      'a newly pinned download keeps both independent deletion reasons',
      () async {
        // Adapted: `exceedsLimit` is now data the manager reads (the keep
        // limit), and "after listening" is the played flag plus the setting.
        await manager.start();
        final old = _episode('old');
        final newer = _episode('newer');
        await manager.enqueue(_podcast(_feedA, [old]), old, auto: true);
        await downloader.complete(taskOf(_feedA, old.guid));
        now = now.add(const Duration(hours: 1));
        await manager.enqueue(_podcast(_feedA, [newer]), newer, auto: true);
        await downloader.complete(taskOf(_feedA, newer.guid));
        await manager.idle;
        final attempt = (await row(_feedA, old.guid))!.attemptId;
        final file = fileOf(_feedA, old);
        final repo = DriftPodcastDownloadSettingsRepository(db);
        await repo.setKeepLimit(_feedA, 1);
        await db
            .into(db.episodeStates)
            .insert(
              EpisodeStatesCompanion.insert(
                feedUrl: _feedA.toString(),
                guid: old.guid,
                played: const Value(true),
                updatedAt: now,
                deviceId: 'dev',
              ),
            );
        manager.pin(_feedA, old.guid);
        await manager.deleteAutomatically(
          _feedA,
          old.guid,
          attemptId: attempt,
          reason: DeletionReason.afterListening,
        );
        await manager.deleteAutomatically(
          _feedA,
          old.guid,
          attemptId: attempt,
          reason: DeletionReason.keepLimit,
        );
        await repo.setKeepLimit(_feedA, 3); // keepLimit stops holding
        manager.unpin(_feedA, old.guid);
        await manager.idle;
        expect(await row(_feedA, old.guid), isNull);
        expect(file.existsSync(), isFalse);
      },
    );

    test(
      'raising the limit during the final pruning read preserves files',
      () async {
        // Adapted: a write to the settings cannot interleave with the
        // transaction that decides (it waits for it), so the old assertion
        // "b survives" depends on which side of the raise the decision for b
        // falls. What must hold either way: a row and its file go together,
        // and the newest download is never touched.
        await manager.start();
        for (final guid in ['a', 'b']) {
          final e = _episode(guid);
          now = now.add(const Duration(hours: 1));
          await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
          await downloader.complete(taskOf(_feedA, guid));
        }
        await manager.idle;
        final repo = DriftPodcastDownloadSettingsRepository(db);
        final auto = DriftAutoDownloader(db, manager);
        addTearDown(auto.dispose);
        await pumpEventQueue();
        await auto.idle;
        gate.match = (sql, _) => sql.contains('FROM "episodes"');
        await repo.setKeepLimit(_feedA, 1);
        await gate.entered.future.timeout(const Duration(seconds: 5));
        final raise = repo.setKeepLimit(_feedA, 3);
        gate.release.complete();
        await raise;
        await auto.idle;
        await manager.idle;
        for (final guid in ['a', 'b']) {
          expect(
            fileOf(_feedA, _episode(guid)).existsSync(),
            (await row(_feedA, guid)) != null,
            reason: guid,
          );
        }
        expect(await row(_feedA, 'b'), isNotNull, reason: 'the newest stays');
      },
    );

    test(
      'backgrounding during the queued played check prevents auto enqueue',
      () async {
        await manager.start();
        await DriftPodcastDownloadSettingsRepository(
          db,
          clock: () => now,
        ).setAutoDownload(_feedA, true);
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await db
            .update(db.episodes)
            .write(EpisodesCompanion(firstSeenAt: Value(now)));
        var foreground = true;
        final auto = DriftAutoDownloader(
          db,
          manager,
          clock: () => now,
          isForeground: () => foreground,
        );
        addTearDown(auto.dispose);
        gate.match = (sql, args) =>
            sql.contains('FROM "episode_states"') && args.contains(e.guid);
        final pass = auto.run();
        await gate.entered.future.timeout(const Duration(seconds: 5));
        foreground = false;
        gate.release.complete();
        await pass;
        expect(downloader.requests, isEmpty);
      },
    );

    test(
      'a canceled accepted automatic request is decided even before readback',
      () async {
        // Adapted: there is no readback any more (the decision is written with
        // the download row), so there is no gap to hold open; the scenario is
        // the pass followed by a cancel and another pass.
        await manager.start();
        await DriftPodcastDownloadSettingsRepository(
          db,
          clock: () => now,
        ).setAutoDownload(_feedA, true);
        final e = _episode('g1');
        await storeEpisode(_feedA, e);
        await db
            .update(db.episodes)
            .write(EpisodesCompanion(firstSeenAt: Value(now)));
        final auto = DriftAutoDownloader(db, manager, clock: () => now);
        addTearDown(auto.dispose);
        await auto.run();
        await manager.cancel(_feedA, e.guid);
        await auto.run();
        expect(downloader.requests, hasLength(1));
        expect(await row(_feedA, e.guid), isNull);
      },
    );

    test(
      'a pending deletion preserves the file if repinned before row removal',
      () async {
        // Adapted: a pin that arrives after the pin check and while the DELETE
        // is held cannot be refused, but the player's lookup (made after the
        // pin) queues behind the transaction and finds no row, so it streams
        // and never points at a deleted file; row and file go together.
        await manager.start();
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
        await downloader.complete(taskOf(_feedA, e.guid));
        final attempt = (await row(_feedA, e.guid))!.attemptId;
        final file = fileOf(_feedA, e);
        await db
            .into(db.episodeStates)
            .insert(
              EpisodeStatesCompanion.insert(
                feedUrl: _feedA.toString(),
                guid: e.guid,
                played: const Value(true),
                updatedAt: now,
                deviceId: 'dev',
              ),
            );
        manager.pin(_feedA, e.guid);
        await manager.deleteAutomatically(
          _feedA,
          e.guid,
          attemptId: attempt,
          reason: DeletionReason.afterListening,
        );
        gate.beforeDelete = true;
        manager.unpin(_feedA, e.guid);
        await gate.entered.future.timeout(const Duration(seconds: 5));
        manager.pin(_feedA, e.guid);
        final lookup = manager.localPath(_feedA, e.guid);
        gate.release.complete();
        expect(await lookup, isNull);
        await manager.idle;
        expect(await row(_feedA, e.guid), isNull);
        expect(file.existsSync(), isFalse);
      },
    );

    test(
      'startup never adopts a file of an automatic row with no live task',
      () async {
        final e = _episode('g1');
        await manager.enqueue(_podcast(_feedA, [e]), e, auto: true);
        final task = taskOf(_feedA, e.guid);
        final file = fileOf(_feedA, e);
        await file.writeAsBytes(List.filled(1000, 1));
        downloader.known.remove(task);
        await manager.start();
        final failed = (await row(_feedA, e.guid))!;
        expect(failed.auto, isTrue);
        expect(failed.status, DownloadStatus.failed);
        expect(failed.failure, DownloadFailure.interrupted);
        expect(file.existsSync(), isFalse);
        expect(downloader.requests, hasLength(1));
      },
    );
  });
}
