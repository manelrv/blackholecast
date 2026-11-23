import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feedA = Uri.parse('https://a.example.com/feed');
final _feedB = Uri.parse('https://b.example.com/feed');

Episode _ep(String guid) => Episode(
  guid: guid,
  title: 'Episode $guid',
  enclosure: Enclosure(
    url: Uri.parse('https://cdn.example.com/$guid.mp3'),
    lengthBytes: 1000,
  ),
);

Uint8List _json(String text) => Uint8List.fromList(text.codeUnits);

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late DriftDownloadManager manager;
  var now = DateTime.utc(2026, 5, 1, 10);

  Directory companions() => Directory('${dir.path}/companions');
  File companionFile(Uri feed, String guid) => File(
    '${companions().path}/${companionFileName(feed, guid, CompanionKind.chapters)}',
  );

  Future<void> storePodcast(Uri feed) => db
      .into(db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: feed.toString(),
          title: 'P',
          type: 'episodic',
          addedAt: now,
          updatedAt: now,
          deviceId: 'dev',
        ),
      );

  /// Downloads [guid] completely and returns its attempt id.
  Future<String> download(Uri feed, String guid, {bool auto = false}) async {
    final e = _ep(guid);
    await manager.enqueue(
      Podcast(feedUrl: feed, title: 'P', episodes: [e]),
      e,
      auto: auto,
    );
    final id = downloader.requests
        .lastWhere((r) => r.taskId.startsWith(downloadKeyHash(feed, guid)))
        .taskId;
    await downloader.complete(id);
    await manager.idle;
    return id;
  }

  Future<bool> save(Uri feed, String guid, String text) =>
      manager.saveCompanion(feed, guid, CompanionKind.chapters, _json(text));

  Future<Uint8List?> read(Uri feed, String guid) =>
      manager.readCompanion(feed, guid, CompanionKind.chapters);

  setUp(() async {
    now = DateTime.utc(2026, 5, 1, 10);
    db = AppDatabase(NativeDatabase.memory());
    await storePodcast(_feedA);
    await storePodcast(_feedB);
    dir = await Directory.systemTemp.createTemp('companions_test');
    downloader = FakeDownloader(dir.path);
    manager = DriftDownloadManager(
      db,
      downloader,
      FakePlaybackSettingsRepository(),
      userAgent: 'BlackholeCast/test',
      clock: () => now,
    );
    await manager.start();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  group('saving', () {
    test('keeps the file next to the download and reads it back', () async {
      await download(_feedA, 'g1');
      expect(await save(_feedA, 'g1', '{"chapters":[]}'), isTrue);
      expect(
        String.fromCharCodes((await read(_feedA, 'g1'))!),
        '{"chapters":[]}',
      );
      expect(companionFile(_feedA, 'g1').existsSync(), isTrue);
      // The name reveals nothing about the episode.
      expect(companionFile(_feedA, 'g1').path, isNot(contains('g1')));
    });

    test('is refused unless the episode is downloaded', () async {
      // Never requested.
      expect(await save(_feedA, 'nothing', 'x'), isFalse);
      // Queued and running.
      final e = _ep('g1');
      await manager.enqueue(
        Podcast(feedUrl: _feedA, title: 'P', episodes: [e]),
        e,
      );
      expect(await save(_feedA, 'g1', 'x'), isFalse);
      final id = downloader.requests.single.taskId;
      downloader.running(id, progress: 0.5, expectedBytes: 1000);
      await manager.idle;
      expect(await save(_feedA, 'g1', 'x'), isFalse);
      // Failed (the completion did not prove a whole file).
      await downloader.complete(id, bytes: 10, contentLength: 1000);
      await manager.idle;
      expect((await manager.get(_feedA, 'g1'))!.status, DownloadStatus.failed);
      expect(await save(_feedA, 'g1', 'x'), isFalse);
      expect(companions().existsSync() ? companions().listSync() : [], isEmpty);
      expect(await read(_feedA, 'g1'), isNull);
    });

    test('rejects empty and oversized content', () async {
      await download(_feedA, 'g1');
      expect(await save(_feedA, 'g1', ''), isFalse);
      final big = Uint8List(CompanionKind.chapters.maxBytes + 1);
      expect(
        await manager.saveCompanion(_feedA, 'g1', CompanionKind.chapters, big),
        isFalse,
      );
      expect(await read(_feedA, 'g1'), isNull);
    });

    test('saving again replaces the content', () async {
      await download(_feedA, 'g1');
      await save(_feedA, 'g1', 'one');
      await save(_feedA, 'g1', 'two');
      expect(String.fromCharCodes((await read(_feedA, 'g1'))!), 'two');
      expect(companions().listSync(), hasLength(1));
    });

    test(
      'is never the audio: sizes, path and state are those of the audio',
      () async {
        await download(_feedA, 'g1');
        final before = await manager.get(_feedA, 'g1');
        final path = await manager.localPath(_feedA, 'g1');
        await save(_feedA, 'g1', 'x' * 5000);
        final after = await manager.get(_feedA, 'g1');
        expect(after!.status, DownloadStatus.downloaded);
        expect(after.bytes, before!.bytes);
        expect(after.totalBytes, before.totalBytes);
        expect(after.attemptId, before.attemptId);
        expect(await manager.localPath(_feedA, 'g1'), path);
        expect(await manager.watchTotalBytes().first, 1000);
        expect((await db.select(db.downloads).getSingle()).bytes, 1000);
      },
    );

    test('belongs to its own episode only', () async {
      await download(_feedA, 'g1');
      await download(_feedA, 'g2');
      await download(_feedB, 'g1');
      await save(_feedA, 'g1', 'A1');
      expect(await read(_feedA, 'g2'), isNull);
      expect(await read(_feedB, 'g1'), isNull);
      expect(String.fromCharCodes((await read(_feedA, 'g1'))!), 'A1');
    });

    test('the feed URL is normalized like everywhere else', () async {
      await download(_feedA, 'g1');
      await manager.saveCompanion(
        Uri.parse('HTTPS://A.example.com:443/feed'),
        'g1',
        CompanionKind.chapters,
        _json('x'),
      );
      expect(await read(_feedA, 'g1'), isNotNull);
    });
  });

  group('reading', () {
    test('gives nothing for a file that was not written by a save', () async {
      await download(_feedA, 'g1');
      companions().createSync(recursive: true);
      companionFile(_feedA, 'g1').writeAsBytesSync(Uint8List(2 * 1024 * 1024));
      expect(await read(_feedA, 'g1'), isNull, reason: 'over the size cap');
    });

    test(
      'gives nothing once the download row is gone, whatever is on disk',
      () async {
        await download(_feedA, 'g1');
        await save(_feedA, 'g1', 'x');
        await db.delete(db.downloads).go();
        expect(await read(_feedA, 'g1'), isNull);
      },
    );
  });

  group('deleting', () {
    Future<void> seedTwo() async {
      await download(_feedA, 'g1');
      await download(_feedA, 'g2');
      await download(_feedB, 'g3');
      await save(_feedA, 'g1', 'x');
      await save(_feedA, 'g2', 'x');
      await save(_feedB, 'g3', 'x');
    }

    test('delete removes the companion of that episode only', () async {
      await seedTwo();
      await manager.delete(_feedA, 'g1');
      expect(companionFile(_feedA, 'g1').existsSync(), isFalse);
      expect(companionFile(_feedA, 'g2').existsSync(), isTrue);
      expect(companionFile(_feedB, 'g3').existsSync(), isTrue);
    });

    test(
      'deletePodcast (unsubscribe) removes the podcast companions',
      () async {
        await seedTwo();
        await manager.deletePodcast(_feedA);
        expect(companionFile(_feedA, 'g1').existsSync(), isFalse);
        expect(companionFile(_feedA, 'g2').existsSync(), isFalse);
        expect(companionFile(_feedB, 'g3').existsSync(), isTrue);
      },
    );

    test('deleteAll removes every companion', () async {
      await seedTwo();
      await manager.deleteAll();
      expect(companions().listSync(), isEmpty);
    });

    test('an automatic deletion (after listening) removes it', () async {
      final attempt = await download(_feedA, 'g1', auto: true);
      await save(_feedA, 'g1', 'x');
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: _feedA.toString(),
              guid: 'g1',
              played: const Value(true),
              updatedAt: now,
              deviceId: 'dev',
            ),
          );
      await manager.deleteAutomatically(
        _feedA,
        'g1',
        attemptId: attempt,
        reason: DeletionReason.afterListening,
      );
      expect(await manager.get(_feedA, 'g1'), isNull);
      expect(companionFile(_feedA, 'g1').existsSync(), isFalse);
    });

    test('a pinned episode keeps its companion with its audio', () async {
      final attempt = await download(_feedA, 'g1', auto: true);
      await save(_feedA, 'g1', 'x');
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: _feedA.toString(),
              guid: 'g1',
              played: const Value(true),
              updatedAt: now,
              deviceId: 'dev',
            ),
          );
      manager.pin(_feedA, 'g1');
      await manager.deleteAutomatically(
        _feedA,
        'g1',
        attemptId: attempt,
        reason: DeletionReason.afterListening,
      );
      expect(companionFile(_feedA, 'g1').existsSync(), isTrue);
      expect(await read(_feedA, 'g1'), isNotNull);
    });

    test('a save that comes after the delete is refused', () async {
      await download(_feedA, 'g1');
      await manager.delete(_feedA, 'g1');
      expect(await save(_feedA, 'g1', 'x'), isFalse);
      expect(companionFile(_feedA, 'g1').existsSync(), isFalse);
    });

    test(
      'a record whose audio file is gone takes the companion with it',
      () async {
        await download(_feedA, 'g1');
        await save(_feedA, 'g1', 'x');
        final audio = downloader.requests.single.fileName;
        File('${dir.path}/$audio').deleteSync();
        expect(await manager.localPath(_feedA, 'g1'), isNull);
        expect(companionFile(_feedA, 'g1').existsSync(), isFalse);
      },
    );
  });

  test('keep-limit deletion removes only the selected companion', () async {
    final attempts = <String, String>{};
    for (final guid in ['old', 'a', 'b', 'c']) {
      attempts[guid] = await download(_feedA, guid, auto: true);
      expect(await save(_feedA, guid, guid), isTrue);
      now = now.add(const Duration(hours: 1));
    }
    await manager.deleteAutomatically(
      _feedA,
      'old',
      attemptId: attempts['old']!,
      reason: DeletionReason.keepLimit,
    );
    expect(await manager.get(_feedA, 'old'), isNull);
    expect(companionFile(_feedA, 'old').existsSync(), isFalse);
    for (final guid in ['a', 'b', 'c']) {
      expect(await read(_feedA, guid), guid.codeUnits);
    }
    expect(await manager.watchTotalBytes().first, 3000);
  });

  test('a linked companions directory is never written, read or deleted', () async {
    await download(_feedA, 'g1');
    final foreign = await Directory.systemTemp.createTemp('foreign_companions');
    addTearDown(() => foreign.delete(recursive: true));
    final planted = File(
      '${foreign.path}/${companionFileName(_feedA, 'g1', CompanionKind.chapters)}',
    )..writeAsStringSync('planted');
    Link(companions().path).createSync(foreign.path);
    expect(await save(_feedA, 'g1', 'x'), isFalse);
    expect(await read(_feedA, 'g1'), isNull);
    await manager.delete(_feedA, 'g1');
    expect(planted.readAsStringSync(), 'planted');
    expect(foreign.listSync(), hasLength(1));
  });

  group('start-up cleanup', () {
    test(
      'removes our companions no downloaded row owns, keeps the rest',
      () async {
        await download(_feedA, 'g1');
        await save(_feedA, 'g1', 'x');
        // An orphan (the row was removed while the app was away), a temp file
        // of a write that never finished, and a stranger.
        final orphan = companionFile(_feedA, 'orphan')..writeAsBytesSync([1]);
        final temp = File('${orphan.path}.tmp')..writeAsBytesSync([1]);
        final stranger = File('${companions().path}/notes.txt')
          ..writeAsBytesSync([1]);
        final audio = File(
          '${dir.path}/${downloader.requests.single.fileName}',
        );

        final fresh = DriftDownloadManager(
          db,
          downloader,
          FakePlaybackSettingsRepository(),
          userAgent: 'BlackholeCast/test',
        );
        await fresh.start();
        await fresh.idle;

        expect(orphan.existsSync(), isFalse);
        expect(temp.existsSync(), isFalse);
        expect(
          stranger.existsSync(),
          isTrue,
          reason: 'files that are not ours are never touched',
        );
        expect(companionFile(_feedA, 'g1').existsSync(), isTrue);
        expect(audio.existsSync(), isTrue);
        expect(await fresh.get(_feedA, 'g1'), isNotNull);
        await fresh.dispose();
      },
    );

    test('a companion of a failed download does not survive', () async {
      await download(_feedA, 'g1');
      final id = downloader.requests.single.taskId;
      await save(_feedA, 'g1', 'x');
      await (db.update(db.downloads))
          .write(const DownloadsCompanion(state: Value('failed')));
      final fresh = DriftDownloadManager(
        db,
        downloader,
        FakePlaybackSettingsRepository(),
        userAgent: 'BlackholeCast/test',
      );
      await fresh.start();
      await fresh.idle;
      expect(companionFile(_feedA, 'g1').existsSync(), isFalse);
      expect(id, isNotEmpty);
      await fresh.dispose();
    });
  });

  group('naming', () {
    test(
      'companion names are hashed, owned by the episode and recognizable',
      () {
        final name = companionFileName(_feedA, 'g1', CompanionKind.chapters);
        expect(name, startsWith(downloadKeyHash(_feedA, 'g1')));
        expect(name, endsWith('.chapters.json'));
        expect(isCompanionFileName(name), isTrue);
        expect(isCompanionFileName('$name.tmp'), isTrue);
        expect(isManagedFileName(name), isFalse, reason: 'never an audio file');
        for (final bad in [
          'notes.txt',
          '../$name',
          'a/$name',
          '${name}x',
          '',
        ]) {
          expect(isCompanionFileName(bad), isFalse, reason: bad);
        }
      },
    );
  });
}
