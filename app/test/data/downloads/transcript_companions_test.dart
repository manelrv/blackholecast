import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feed = Uri.parse('https://a.example.com/feed');

Episode _ep(String guid) => Episode(
  guid: guid,
  title: 'Episode $guid',
  enclosure: Enclosure(
    url: Uri.parse('https://cdn.example.com/$guid.mp3'),
    lengthBytes: 1000,
  ),
);

/// The transcript companion next to the chapters one: same rules, same
/// directory, deleted with the download, swept at start-up.
void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late DriftDownloadManager manager;
  final now = DateTime.utc(2026, 5, 1, 10);

  Directory companions() => Directory('${dir.path}/companions');
  File fileOf(String guid, CompanionKind kind) =>
      File('${companions().path}/${companionFileName(_feed, guid, kind)}');

  Future<void> download(String guid) async {
    final e = _ep(guid);
    await manager.enqueue(
      Podcast(feedUrl: _feed, title: 'P', episodes: [e]),
      e,
    );
    final id = downloader.requests
        .lastWhere((r) => r.taskId.startsWith(downloadKeyHash(_feed, guid)))
        .taskId;
    await downloader.complete(id);
    await manager.idle;
  }

  Future<bool> save(String guid, CompanionKind kind, List<int> bytes) =>
      manager.saveCompanion(_feed, guid, kind, bytes);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: _feed.toString(),
            title: 'P',
            type: 'episodic',
            addedAt: now,
            updatedAt: now,
            deviceId: 'dev',
          ),
        );
    dir = await Directory.systemTemp.createTemp('transcript_companions_test');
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

  test('the name is derived from the episode and ends in the kind suffix', () {
    final name = companionFileName(_feed, 'g1', CompanionKind.transcript);
    expect(name, endsWith('.${CompanionKind.transcript.fileSuffix}'));
    expect(isCompanionFileName(name), isTrue);
    expect(isCompanionFileName('$name.tmp'), isTrue);
    expect(name, isNot(contains('g1')));
    expect(name, isNot(companionFileName(_feed, 'g1', CompanionKind.chapters)));
  });

  test('saves and reads next to the chapters file, each its own', () async {
    await download('g1');
    expect(await save('g1', CompanionKind.chapters, [1, 2]), isTrue);
    expect(await save('g1', CompanionKind.transcript, [3, 4, 5]), isTrue);
    expect(await manager.readCompanion(_feed, 'g1', CompanionKind.chapters), [
      1,
      2,
    ]);
    expect(await manager.readCompanion(_feed, 'g1', CompanionKind.transcript), [
      3,
      4,
      5,
    ]);
    expect(companions().listSync(), hasLength(2));
    // Still no effect on the download.
    expect(await manager.watchTotalBytes().first, 1000);
  });

  test('is refused unless downloaded, empty or over its cap', () async {
    expect(await save('nothing', CompanionKind.transcript, [1]), isFalse);
    await download('g1');
    expect(await save('g1', CompanionKind.transcript, const []), isFalse);
    expect(
      await save(
        'g1',
        CompanionKind.transcript,
        Uint8List(CompanionKind.transcript.maxBytes + 1),
      ),
      isFalse,
    );
    expect(
      await save(
        'g1',
        CompanionKind.transcript,
        Uint8List(CompanionKind.transcript.maxBytes),
      ),
      isTrue,
    );
    // The chapters cap is untouched.
    expect(
      await save(
        'g1',
        CompanionKind.chapters,
        Uint8List(CompanionKind.chapters.maxBytes + 1),
      ),
      isFalse,
    );
  });

  test('goes with the download: delete removes both companions', () async {
    await download('g1');
    await save('g1', CompanionKind.chapters, [1]);
    await save('g1', CompanionKind.transcript, [2]);
    await manager.delete(_feed, 'g1');
    expect(fileOf('g1', CompanionKind.chapters).existsSync(), isFalse);
    expect(fileOf('g1', CompanionKind.transcript).existsSync(), isFalse);
    expect(
      await manager.readCompanion(_feed, 'g1', CompanionKind.transcript),
      isNull,
    );
  });

  test(
    'start-up removes transcript orphans and unfinished writes only',
    () async {
      await download('g1');
      await save('g1', CompanionKind.transcript, [1]);
      final orphan = fileOf('orphan', CompanionKind.transcript)
        ..writeAsBytesSync([1]);
      final temp = File('${orphan.path}.tmp')..writeAsBytesSync([1]);
      final stranger = File('${companions().path}/transcript.bin')
        ..writeAsBytesSync([1]);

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
      expect(stranger.existsSync(), isTrue);
      expect(fileOf('g1', CompanionKind.transcript).existsSync(), isTrue);
      await fresh.dispose();
    },
  );
}
