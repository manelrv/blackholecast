import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_search_service.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_search_repository.dart';

/// End to end (T1 of `odd/tasks/transcripts.md`, S4, review R3-001): a
/// download deleted while its saved transcript is being indexed must not
/// leave that never-opened transcript searchable. Real database, real
/// download manager, real service and real drift index; the only addition is
/// a gate between reading the saved transcript and the index write.
final _feed = Uri.parse('https://a.example.com/feed');
final _vtt = Uri.parse('https://a.example.com/t/g1.vtt');
final _vtt2 = Uri.parse('https://a.example.com/t/g1b.vtt');

/// A [TranscriptIndex] whose [replace] waits for [release] once [armed].
class _GatedIndex implements TranscriptIndex {
  _GatedIndex(this.inner);

  final TranscriptIndex inner;
  bool armed = false;
  final reached = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> replace(
    Uri feedUrl,
    String guid,
    Transcript transcript, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  }) async {
    if (armed) {
      if (!reached.isCompleted) reached.complete();
      await release.future;
    }
    return inner.replace(
      feedUrl,
      guid,
      transcript,
      source: source,
      stamp: stamp,
    );
  }

  @override
  Future<TranscriptIndexEntry?> entry(Uri feedUrl, String guid) =>
      inner.entry(feedUrl, guid);

  @override
  Future<void> removeGenerated(Uri feedUrl, String guid) =>
      inner.removeGenerated(feedUrl, guid);

  @override
  Future<void> markOpened(Uri feedUrl, String guid) =>
      inner.markOpened(feedUrl, guid);
}

String _vttBody(String text) =>
    'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n$text\n';

Episode _episode(String guid, List<Uri> files) => Episode(
  guid: guid,
  title: 'Episode $guid',
  enclosure: Enclosure(
    url: Uri.parse('https://cdn.example.com/$guid.mp3'),
    lengthBytes: 1000,
  ),
  transcripts: [
    for (final f in files) TranscriptRef(url: f, mimeType: 'text/vtt'),
  ],
);

void main() {
  final now = DateTime.utc(2026, 5, 1, 10);
  late AppDatabase db;
  late Directory dir;
  late FakeDownloader downloader;
  late DriftDownloadManager manager;
  late _GatedIndex index;
  late Map<Uri, String> files;
  late List<TranscriptsService> built;

  TranscriptsService build(TranscriptIndex? withIndex) {
    final service = TranscriptsService(
      http: CompanionHttp(
        client: MockClient.streaming(
          (request, _) async => http.StreamedResponse(
            Stream.value(utf8.encode(files[request.url] ?? '')),
            files.containsKey(request.url) ? 200 : 404,
          ),
        ),
        userAgent: 'test',
      ),
      store: manager,
      credentials: FakeCredentialStore(),
      deviceLanguage: () => 'en',
      index: withIndex,
      isDownloaded: (feed, guid) async =>
          (await manager.get(feed, guid))?.status == DownloadStatus.downloaded,
    );
    built.add(service);
    return service;
  }

  Future<void> download(Episode e) async {
    await manager.enqueue(Podcast(feedUrl: _feed, title: 'P'), e);
    final id = downloader.requests
        .lastWhere((r) => r.taskId.startsWith(downloadKeyHash(_feed, e.guid)))
        .taskId;
    await downloader.complete(id);
    await manager.idle;
  }

  Future<List<String>> lineGuids() async => [
    for (final r
        in await db
            .customSelect(
              'SELECT DISTINCT guid FROM transcript_lines ORDER BY guid',
            )
            .get())
      r.read<String>('guid'),
  ];

  Future<int> entryCount() async =>
      (await db
              .customSelect('SELECT count(*) AS n FROM transcript_indexed')
              .getSingle())
          .read<int>('n');

  Future<List<String>> hits(String word) async {
    final results = await DriftSearchService(
      db,
      FakeSearchRepository(),
    ).search(word, includeDirectory: false).last;
    return [for (final h in results.transcripts.items) h.episode.guid];
  }

  Future<void> settle() async {
    for (final s in built) {
      await s.idle;
    }
  }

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
    dir = await Directory.systemTemp.createTemp('transcripts_delete_test');
    downloader = FakeDownloader(dir.path);
    manager = DriftDownloadManager(
      db,
      downloader,
      FakePlaybackSettingsRepository(),
      userAgent: 'BlackholeCast/test',
      clock: () => now,
    );
    await manager.start();
    index = _GatedIndex(DriftTranscriptIndex(db));
    files = {_vtt: _vttBody('zanahoria cruda'), _vtt2: _vttBody('berenjena')};
    built = [];
  });
  tearDown(() async {
    if (!index.release.isCompleted) index.release.complete();
    await settle();
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  /// Starts [start] with the index gated, waits until it is at the gate,
  /// runs [remove], then lets the write go and waits for the service.
  Future<void> pausedDuring(
    Future<void> Function() start,
    Future<void> Function() remove,
  ) async {
    index.armed = true;
    final running = start();
    await index.reached.future.timeout(const Duration(seconds: 10));
    await remove();
    index.release.complete();
    await running;
    await settle();
  }

  final removals = <String, Future<void> Function()>{
    'delete': () => manager.delete(_feed, 'g1'),
    'deleteAll': () => manager.deleteAll(),
    'deletePodcast': () => manager.deletePodcast(_feed),
  };

  for (final MapEntry(key: name, value: remove) in removals.entries) {
    test('saveForDownload paused at the index write, then $name: a '
        'never-opened transcript is not searchable', () async {
      final e = _episode('g1', [_vtt]);
      await download(e);
      await pausedDuring(() => build(index).saveForDownload(_feed, e), remove);
      expect(await manager.get(_feed, 'g1'), isNull);
      expect(await lineGuids(), isEmpty);
      expect(await entryCount(), 0);
      expect(await hits('zanahoria'), isEmpty);
    });
  }

  test('start-up backfill (a transcript already saved, no index rows) paused '
      'at the index write, then delete: not searchable', () async {
    final e = _episode('g1', [_vtt]);
    await download(e);
    // Saved by a service with no index (a download finished before search).
    await build(null).saveForDownload(_feed, e);
    expect(await lineGuids(), isEmpty);
    await pausedDuring(
      () => build(index).saveForDownload(_feed, e),
      () => manager.delete(_feed, 'g1'),
    );
    expect(await manager.get(_feed, 'g1'), isNull);
    expect(await lineGuids(), isEmpty);
    expect(await entryCount(), 0);
    expect(await hits('zanahoria'), isEmpty);
  });

  test('a transcript the user opened keeps its lines through the same '
      'sequence', () async {
    final e = _episode('g1', [_vtt]);
    await download(e);
    final service = build(index);
    await service.saveForDownload(_feed, e);
    // The listener opens the saved transcript in the sheet.
    expect((await service.load(_feed, e, e.transcripts.single))!.segments, [
      isA<TranscriptSegment>(),
    ]);
    await settle();
    expect(await hits('zanahoria'), ['g1']);
    // The feed now lists another file first: a new save is indexed as the
    // download's, and is paused at the write while the download is deleted.
    final changed = _episode('g1', [_vtt2]);
    await pausedDuring(
      () => service.saveForDownload(_feed, changed),
      () => manager.delete(_feed, 'g1'),
    );
    expect(await manager.get(_feed, 'g1'), isNull);
    expect(await lineGuids(), ['g1']);
    expect(await entryCount(), 1);
    expect(await hits('zanahoria'), ['g1']);
    expect(await hits('berenjena'), isEmpty);
  });
}
