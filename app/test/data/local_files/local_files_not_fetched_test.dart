import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

/// The reserved feed URL of My files is not a feed and not a download: nothing
/// that takes a feed URL ever fetches it.
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a download of a local file is never requested', () async {
    final dir = await Directory.systemTemp.createTemp('local_not_fetched');
    addTearDown(() => dir.delete(recursive: true));
    final downloader = FakeDownloader(dir.path);
    final manager = DriftDownloadManager(
      db,
      downloader,
      FakePlaybackSettingsRepository(),
      userAgent: 'test',
    );
    addTearDown(manager.dispose);
    await manager.start();

    final file = LocalFile(
      id: 'abc',
      title: 'Song',
      path: '/s/abc.mp3',
      originalName: 'song.mp3',
      sizeBytes: 1,
      mimeType: 'audio/mpeg',
      addedAt: DateTime.utc(2026),
    );
    await manager.enqueue(file.podcast, file.episode);

    expect(downloader.requests, isEmpty);
    expect(await db.select(db.downloads).get(), isEmpty);
    expect(await db.select(db.episodes).get(), isEmpty);
  });

  test('subscribing to or refreshing the reserved URL fetches nothing and '
      'stores nothing', () async {
    final requests = <Uri>[];
    final repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response('', 200);
        }),
        userAgent: 'test',
      ),
    );

    await expectLater(
      repository.subscribe(localFilesFeedUrl),
      throwsA(anything),
    );
    await repository
        .refresh(localFilesFeedUrl)
        .then<void>((_) {}, onError: (_) {});

    expect(requests, isEmpty);
    expect(await db.select(db.podcasts).get(), isEmpty);
    expect(await db.select(db.episodes).get(), isEmpty);
  });
}
