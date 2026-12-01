import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_search_service.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_search_repository.dart';

/// Deleting a download (T1 of `odd/tasks/transcripts.md`, S4, privacy): the
/// transcript lines that came from the download and that the listener never
/// opened in the sheet go with it; the lines of a transcript they opened stay
/// (the text is known to them). Every way a download goes counts: one, all,
/// the automatic cleanup, a missing file found at start-up.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  final now = DateTime.utc(2026, 5, 1, 10);
  late AppDatabase db;
  late Directory dir;
  late DriftDownloadManager manager;
  late DriftTranscriptIndex index;

  Episode episode(String guid) => Episode(
    guid: guid,
    title: 'Título $guid',
    description: '<p>Notas de <b>$guid</b></p>',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  );

  const text = Transcript(
    synced: true,
    segments: [TranscriptSegment(start: Duration.zero, text: 'hola')],
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('search_download_test');
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feed.toString(),
            title: 'P',
            type: 'episodic',
            addedAt: now,
            updatedAt: now,
            deviceId: 'd',
            removed: const Value(false),
          ),
        );
    for (final g in ['g1', 'g2', 'g3']) {
      await db
          .into(db.episodes)
          .insert(
            EpisodesCompanion.insert(
              feedUrl: feed.toString(),
              guid: g,
              feedIndex: 0,
              title: g,
              description: const Value(''),
              enclosureUrl: 'https://cdn.example.com/$g.mp3',
              type: 'full',
            ),
          );
    }
    index = DriftTranscriptIndex(db);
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
            .customSelect(
              'SELECT DISTINCT guid FROM transcript_lines ORDER BY guid',
            )
            .get())
      r.read<String>('guid'),
  ];

  Future<List<String>> entries() async => [
    for (final r
        in await db
            .customSelect('SELECT guid FROM transcript_indexed ORDER BY guid')
            .get())
      r.read<String>('guid'),
  ];

  Future<void> seed() async {
    for (final g in ['g1', 'g2', 'g3']) {
      await manager.enqueue(Podcast(feedUrl: feed, title: 'P'), episode(g));
    }
    await index.replace(feed, 'g1', text, source: TranscriptSource.download);
    await index.replace(feed, 'g2', text, source: TranscriptSource.opened);
    await index.replace(feed, 'g3', text, source: TranscriptSource.download);
  }

  test('deleting a download removes its never-opened lines, not an '
      'opened transcript, not another episode', () async {
    await seed();
    await manager.delete(feed, 'g1');
    expect(await manager.get(feed, 'g1'), isNull);
    expect(await lines(), ['g2', 'g3']);
    expect(await entries(), ['g2', 'g3']);
    await manager.delete(feed, 'g2');
    expect(await lines(), ['g2', 'g3']);
  });

  test('a download-sourced write that lands after the download was deleted '
      'indexes nothing and keeps opened lines', () async {
    await seed();
    // Indexing read g3's saved transcript, then the download was deleted
    // before the write landed.
    await manager.delete(feed, 'g3');
    await index.replace(feed, 'g3', text, source: TranscriptSource.download);
    expect(await lines(), ['g1', 'g2']);
    expect(await entries(), ['g1', 'g2']);
    // Same for an episode whose transcript the user opened: its lines stay.
    await manager.delete(feed, 'g2');
    await index.replace(feed, 'g2', text, source: TranscriptSource.download);
    expect(await lines(), ['g1', 'g2']);
  });

  test('Delete all removes the lines of every download that was never '
      'opened', () async {
    await seed();
    await manager.deleteAll();
    expect(await lines(), ['g2']);
    expect(await entries(), ['g2']);
  });

  test('deleting the downloads of a podcast does the same', () async {
    await seed();
    await manager.deletePodcast(feed);
    expect(await lines(), ['g2']);
  });

  test('the automatic cleanup after listening does the same', () async {
    await seed();
    final row = await manager.get(feed, 'g1');
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feed.toString(),
            guid: 'g1',
            played: const Value(true),
            updatedAt: now,
            deviceId: 'd',
          ),
        );
    await manager.deleteAutomatically(
      feed,
      'g1',
      attemptId: row!.attemptId,
      reason: DeletionReason.afterListening,
    );
    expect(await manager.get(feed, 'g1'), isNull);
    expect(await lines(), ['g2', 'g3']);
  });

  test('a transcript opened after the download keeps its lines when the '
      'download goes', () async {
    await seed();
    await index.markOpened(feed, 'g3');
    await manager.delete(feed, 'g3');
    expect(await lines(), ['g1', 'g2', 'g3']);
  });

  test('a download that has no indexed lines deletes as before', () async {
    await manager.enqueue(Podcast(feedUrl: feed, title: 'P'), episode('g1'));
    await manager.delete(feed, 'g1');
    expect(await manager.get(feed, 'g1'), isNull);
    expect(await lines(), isEmpty);
  });
  Future<void> breakIndex() => db.customStatement(
    'CREATE TRIGGER broken BEFORE DELETE ON transcript_indexed '
    "BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END",
  );

  Future<void> mark(String guid) => db
      .into(db.settings)
      .insert(SettingRow(key: 'list_download\n$feed\n$guid', value: '1'));

  Future<List<String>> markers() async => [
    for (final r in await db.select(db.settings).get())
      if (r.key.startsWith('list_download')) r.key.split('\n').last,
  ];

  test('an index that fails never fails a deletion: the row and the marker '
      'go, the index is left consistent (R4-001)', () async {
    await seed();
    await mark('g1');
    await breakIndex();
    await manager.delete(feed, 'g1');
    expect(await manager.get(feed, 'g1'), isNull);
    expect(await markers(), isEmpty);
    // The two statements ran in one transaction: lines stay with their entry.
    expect(await lines(), ['g1', 'g2', 'g3']);
    expect(await entries(), ['g1', 'g2', 'g3']);
    expect(await manager.get(feed, 'g2'), isNotNull);
  });

  test('Delete all goes on past an index that fails (R4-001)', () async {
    await seed();
    for (final g in ['g1', 'g2', 'g3']) {
      await mark(g);
    }
    await breakIndex();
    await manager.deleteAll();
    expect(await db.select(db.downloads).get(), isEmpty);
    expect(await markers(), isEmpty);
  });

  test('rows whose cleanup failed are not found once their download is gone '
      '(R1-004 of #83)', () async {
    await seed();
    await breakIndex();
    await manager.delete(feed, 'g1');
    expect(await manager.get(feed, 'g1'), isNull);
    // The transaction restored the rows: they are still stored...
    expect(await lines(), ['g1', 'g2', 'g3']);
    // ...but search hides what only the deleted download held.
    final found = await DriftSearchService(
      db,
      FakeSearchRepository(),
    ).search('hola', includeDirectory: false).last;
    expect([for (final h in found.transcripts.items) h.episode.guid]..sort(), [
      'g2',
      'g3',
    ]);
  });
}
