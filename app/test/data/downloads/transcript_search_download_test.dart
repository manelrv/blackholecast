import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

/// Deleting a download (or all of them) does not touch the transcript lines
/// (T1 of `odd/tasks/transcripts.md`, S4): the text stays known, so it stays
/// searchable until the podcast or the episode goes.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  final gone = Uri.parse('https://b.example.com/feed');
  final now = DateTime.utc(2026, 5, 1, 10);
  late AppDatabase db;
  late Directory dir;
  late DriftDownloadManager manager;

  Episode episode(String guid) => Episode(
    guid: guid,
    title: 'Título $guid',
    description: '<p>Notas de <b>$guid</b></p>',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('search_download_test');
    for (final (url, removed) in [(feed, false), (gone, true)]) {
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: url.toString(),
              title: 'P',
              type: 'episodic',
              addedAt: now,
              updatedAt: now,
              deviceId: 'd',
              removed: Value(removed),
            ),
          );
    }
    manager = DriftDownloadManager(
      db,
      FakeDownloader(dir.path),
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

  Future<List<String>> lines() async => [
    for (final r
        in await db
            .customSelect('SELECT guid FROM transcript_search ORDER BY guid')
            .get())
      r.read<String>('guid'),
  ];

  test('deleting the download keeps the transcript lines', () async {
    await manager.enqueue(Podcast(feedUrl: feed, title: 'P'), episode('g1'));
    await db.customStatement(
      "INSERT INTO transcript_search (feed_url, guid, start_ms, text) "
      "VALUES ('${feed.toString()}', 'g1', 1000, 'hola')",
    );
    await manager.delete(feed, 'g1');
    expect(await manager.get(feed, 'g1'), isNull);
    expect(await lines(), ['g1']);
    await manager.deleteAll();
    expect(await lines(), ['g1']);
  });
}
