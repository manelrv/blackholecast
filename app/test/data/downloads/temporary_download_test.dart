import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

final _feed = Uri.parse('https://a.example.com/feed');

Episode _ep(String guid) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
);

Podcast _podcast(List<Episode> episodes) =>
    Podcast(feedUrl: _feed, title: 'P', episodes: episodes);

void main() {
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late DriftDownloadManager manager;
  final now = DateTime.utc(2026, 12, 2, 10);

  Future<void> complete(Episode e) async {
    final id = downloader.requests.lastWhere((r) => r.url == e.enclosure.url);
    await downloader.complete(id.taskId, bytes: 10);
    await manager.idle;
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('temporary_download_test');
    downloader = FakeDownloader(dir.path);
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: _feed.toString(),
            title: 'P',
            type: 'episodic',
            addedAt: now,
            updatedAt: now,
            deviceId: 'd',
          ),
        );
    manager = DriftDownloadManager(
      db,
      downloader,
      FakePlaybackSettingsRepository(),
      userAgent: 't',
    );
    await manager.start();
  });
  tearDown(() async {
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  test('a temporary download is deleted with its file, without recording a '
      'deletion by the user', () async {
    final e = _ep('g1');
    await manager.enqueue(_podcast([e]), e, temporary: true);
    await complete(e);
    expect((await manager.get(_feed, 'g1'))!.status, DownloadStatus.downloaded);

    expect(await manager.deleteTemporary(_feed, 'g1'), isTrue);
    expect(await manager.get(_feed, 'g1'), isNull);
    expect(dir.listSync(), isEmpty);
    expect([
      for (final r in await db.select(db.settings).get()) r.key,
    ], isNot(contains(startsWith('list_deleted'))));
    // Nothing is marked any more.
    expect(await manager.deleteTemporary(_feed, 'g1'), isFalse);
  });

  test('a user request for the same episode keeps it', () async {
    final e = _ep('g1');
    await manager.enqueue(_podcast([e]), e, temporary: true);
    await manager.enqueue(_podcast([e]), e);
    await complete(e);
    expect(await manager.deleteTemporary(_feed, 'g1'), isFalse);
    expect((await manager.get(_feed, 'g1'))!.status, DownloadStatus.downloaded);
    expect(dir.listSync(), hasLength(1));
  });

  test('a download that already existed is never marked', () async {
    final e = _ep('g1');
    await manager.enqueue(_podcast([e]), e);
    await complete(e);
    await manager.enqueue(_podcast([e]), e, temporary: true);
    expect(await manager.deleteTemporary(_feed, 'g1'), isFalse);
    expect((await manager.get(_feed, 'g1'))!.status, DownloadStatus.downloaded);
  });

  test('deleting by hand clears the mark', () async {
    final e = _ep('g1');
    await manager.enqueue(_podcast([e]), e, temporary: true);
    await complete(e);
    await manager.delete(_feed, 'g1');
    final again = _ep('g1');
    await manager.enqueue(_podcast([again]), again);
    await complete(again);
    expect(await manager.deleteTemporary(_feed, 'g1'), isFalse);
    expect((await manager.get(_feed, 'g1'))!.status, DownloadStatus.downloaded);
  });

  test(
    'an episode that was never requested temporary: nothing is deleted',
    () async {
      expect(await manager.deleteTemporary(_feed, 'nope'), isFalse);
    },
  );
}
