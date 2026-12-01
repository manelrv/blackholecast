import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_transcript_index.dart';

/// transcripts-more T2 (S4): a transcript generated on the device is kept in
/// its own store (outside the download companion folder), indexed with source
/// `generated`, found again whether or not the episode is downloaded, kept
/// when the download goes, deleted per episode or all at once, and it yields
/// to the feed's transcript.
final _feed = Uri.parse('https://feed.example.com/rss');
final _vtt = Uri.parse('https://feed.example.com/t/g1.vtt');

TranscriptSegment _seg(int startMs, String text, {int? endMs}) =>
    TranscriptSegment(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs ?? startMs + 2000),
      text: text,
    );

Episode _episode({List<TranscriptRef> transcripts = const []}) => Episode(
  guid: 'g1',
  title: 'Episode',
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/g1.mp3')),
  transcripts: transcripts,
);

final _segments = [
  _seg(0, 'Bienvenidos al programa de hoy.'),
  _seg(300000, 'Seguimos con la segunda parte.'),
];

Uint8List _legacyCompanion(String vtt) => Uint8List.fromList([
  ...utf8.encode(
    jsonEncode({
      'v': 1,
      'url': generatedTranscriptUrl.toString(),
      'mime': 'text/vtt',
      'generated': true,
    }),
  ),
  0x0A,
  ...utf8.encode(vtt),
]);

const _legacyVtt =
    'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nTexto antiguo generado.\n';

/// A store whose read or list can be paused (after it read) until [gate].
class _GatedStore extends GeneratedTranscriptStore {
  _GatedStore(Directory dir)
    : super(
        directory: () async => Directory('${dir.path}/generated_transcripts'),
      );
  bool pauseRead = false;
  bool pauseList = false;
  final gate = Completer<void>();
  final reached = Completer<void>();

  Future<T> _pause<T>(T value) async {
    if (!reached.isCompleted) {
      reached.complete();
      await gate.future;
    }
    return value;
  }

  @override
  Future<Uint8List?> read(Uri feedUrl, String guid) async {
    final bytes = await super.read(feedUrl, guid);
    return pauseRead ? _pause(bytes) : bytes;
  }

  @override
  Future<List<GeneratedTranscriptInfo>> list() async {
    final all = await super.list();
    return pauseList ? _pause(all) : all;
  }
}

void main() {
  group('with the in-memory store', () {
    late FakeDownloadManager downloads;
    late FakeTranscriptIndex index;
    late String feedBody;
    late Directory dir;
    late _GatedStore store;
    late TranscriptsService service;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('generated_store');
      store = _GatedStore(dir);
      downloads = FakeDownloadManager();
      index = FakeTranscriptIndex();
      feedBody = 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nFrom the feed\n';
      service = TranscriptsService(
        http: CompanionHttp(
          client: MockClient.streaming(
            (request, _) async =>
                http.StreamedResponse(Stream.value(utf8.encode(feedBody)), 200),
          ),
          userAgent: 'test',
        ),
        store: downloads,
        credentials: FakeCredentialStore(),
        deviceLanguage: () => 'en',
        index: index,
        generated: store,
        downloadedEpisodes: () async => [
          for (final d in downloads.all)
            if (d.status == DownloadStatus.downloaded) (d.feedUrl, d.guid),
        ],
        isDownloaded: (feed, guid) async =>
            (await downloads.get(feed, guid))?.status ==
            DownloadStatus.downloaded,
      );
    });
    tearDown(() async {
      await service.idle;
      await dir.delete(recursive: true);
    });

    void markDownloaded() => downloads.seed(
      EpisodeDownload(
        feedUrl: _feed,
        guid: 'g1',
        status: DownloadStatus.downloaded,
        createdAt: DateTime.utc(2026, 1, 1),
        attemptId: 'a',
      ),
    );

    test('saves WebVTT in the generated store with a header (feed, guid, '
        'language, model, created), not beside the download', () async {
      markDownloaded();
      expect(
        await service.saveGenerated(
          _feed,
          _episode(),
          _segments,
          language: 'es',
          model: 'standard',
        ),
        isTrue,
      );
      expect(downloads.companions, isEmpty);
      final files = Directory(
        '${dir.path}/generated_transcripts',
      ).listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
      expect(files, hasLength(2));
      expect(files[0], matches(RegExp(r'^[0-9a-f]{32}\.json$')));
      expect(files[1], matches(RegExp(r'^[0-9a-f]{32}\.vtt$')));
      expect(files[1].substring(0, 32), files[0].substring(0, 32));
      final meta = jsonDecode(
        File('${dir.path}/generated_transcripts/${files[0]}')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(meta['v'], 1);
      expect(meta['feed'], normalizeFeedUrl(_feed).toString());
      expect(meta['guid'], 'g1');
      expect(meta['language'], 'es');
      expect(meta['model'], 'standard');
      expect(DateTime.tryParse(meta['created'] as String), isNotNull);
      final body = File('${dir.path}/generated_transcripts/${files[1]}')
          .readAsStringSync();
      expect(body, startsWith('WEBVTT\n'));
      expect(body, contains('00:05:00.000 --> 00:05:02.000'));
    });

    test('generatedTranscript reads it back as a synced transcript, with '
        'absolute times', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final back = await service.generatedTranscript(_feed, _episode());
      expect(back!.synced, isTrue);
      expect(
        [for (final s in back.segments) s.start.inMilliseconds],
        [0, 300000],
      );
      expect(back.segments.last.text, 'Seguimos con la segunda parte.');
    });

    test('an episode that is not downloaded (streaming) keeps and reads '
        'its generated transcript', () async {
      expect(await service.saveGenerated(_feed, _episode(), _segments), isTrue);
      expect(await service.generatedTranscript(_feed, _episode()), isNotNull);
      expect(downloads.companions, isEmpty);
    });

    test('it is indexed with source generated, which no download deletion '
        'removes', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      await service.idle;
      expect(index.texts(_feed, 'g1'), [
        'Bienvenidos al programa de hoy.',
        'Seguimos con la segunda parte.',
      ]);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.generated);
      expect(
        index.lines[(_feed, 'g1')]!.last.start,
        const Duration(minutes: 5),
      );
    });

    test('reading it does not re-index it nor mark anything opened', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final replaces = index.replaces;
      await service.generatedTranscript(_feed, _episode());
      await service.idle;
      expect(index.marks, 0);
      expect(index.replaces, replaces);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.generated);
    });

    test('generating again replaces the lines, never adds to them', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      await service.saveGenerated(_feed, _episode(), [_seg(0, 'Solo esto.')]);
      expect(index.texts(_feed, 'g1'), ['Solo esto.']);
      final back = await service.generatedTranscript(_feed, _episode());
      expect(back!.segments.length, 1);
      expect((await store.list()).length, 1);
    });

    test('no text is not saved', () async {
      markDownloaded();
      expect(await service.saveGenerated(_feed, _episode(), const []), isFalse);
      expect(
        await service.saveGenerated(_feed, _episode(), [_seg(0, '   ')]),
        isFalse,
      );
      expect(await store.list(), isEmpty);
    });

    test('a transcript too large for the cap is not saved', () async {
      markDownloaded();
      final big = [for (var i = 0; i < 40000; i++) _seg(i * 1000, 'x' * 150)];
      expect(await service.saveGenerated(_feed, _episode(), big), isFalse);
      expect(await store.list(), isEmpty);
    });

    test('the feed\'s transcript wins: it is indexed over the generated '
        'one, the generated file is kept', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final later = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveForDownload(_feed, later);
      expect(index.texts(_feed, 'g1'), ['From the feed']);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
      expect((await service.savedTranscript(_feed, later))!.url, _vtt);
      // Kept (S4), readable on its own.
      expect(await service.generatedTranscript(_feed, later), isNotNull);
      expect((await store.list()).length, 1);
    });

    test('generating while the feed already has a transcript indexed '
        'leaves the feed\'s lines alone', () async {
      markDownloaded();
      final episode = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveForDownload(_feed, episode);
      expect(await service.saveGenerated(_feed, episode, _segments), isTrue);
      await service.idle;
      expect(index.texts(_feed, 'g1'), ['From the feed']);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
      expect((await service.savedTranscript(_feed, episode))!.url, _vtt);
    });

    test('opening a feed file of a streamed episode wins over the generated '
        'lines; the generated file stays', () async {
      final episode = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveGenerated(_feed, episode, _segments);
      final opened = await service.load(_feed, episode, episode.transcripts[0]);
      await service.idle;
      expect(opened!.segments.single.text, 'From the feed');
      expect(index.texts(_feed, 'g1'), ['From the feed']);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.opened);
      expect(await service.generatedTranscript(_feed, episode), isNotNull);
    });

    test(
      'savedTranscript does not report a generated file as a feed one',
      () async {
        markDownloaded();
        await service.saveGenerated(_feed, _episode(), _segments);
        expect(await service.savedTranscript(_feed, _episode()), isNull);
      },
    );

    test('a saveForDownload pass over an episode with no feed transcript '
        'leaves the generated one alone', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      await service.saveForDownload(_feed, _episode());
      expect(await service.generatedTranscript(_feed, _episode()), isNotNull);
      expect(index.texts(_feed, 'g1')!.length, 2);
    });

    test('a legacy generated companion is not read as a feed transcript or '
        'as a generated one before the migration', () async {
      markDownloaded();
      await downloads.saveCompanion(
        _feed,
        'g1',
        CompanionKind.transcript,
        _legacyCompanion(_legacyVtt),
      );
      expect(await service.savedTranscript(_feed, _episode()), isNull);
      expect(await service.generatedTranscript(_feed, _episode()), isNull);
    });

    test('deleteGenerated removes the file and its rows, and only those of '
        'that episode', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final other = Episode(
        guid: 'g2',
        title: 'Other',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/g2.mp3')),
      );
      await service.saveGenerated(_feed, other, [_seg(0, 'Otro episodio.')]);
      await service.deleteGenerated(_feed, _episode());
      expect(await service.generatedTranscript(_feed, _episode()), isNull);
      expect(index.lines[(_feed, 'g1')], isNull);
      expect(index.entryOf(_feed, 'g1'), isNull);
      expect(await service.generatedTranscript(_feed, other), isNotNull);
      expect(index.texts(_feed, 'g2'), ['Otro episodio.']);
    });

    test('deleteGenerated leaves the feed\'s indexed lines of the episode '
        'alone', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final later = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveForDownload(_feed, later);
      await service.deleteGenerated(_feed, later);
      expect(await service.generatedTranscript(_feed, later), isNull);
      expect(index.texts(_feed, 'g1'), ['From the feed']);
    });

    test('a read paused after its snapshot does not put rows back when the '
        'transcript is deleted meanwhile', () async {
      await service.saveGenerated(_feed, _episode(), _segments);
      store.pauseRead = true;
      final read = service.generatedTranscript(_feed, _episode());
      await store.reached.future;
      await service.deleteGenerated(_feed, _episode());
      store.gate.complete();
      await read;
      await service.idle;
      expect(index.entries, isEmpty);
      expect(index.lines, isEmpty);
    });

    Episode other() => Episode(
      guid: 'g2',
      title: 'Other',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/g2.mp3')),
    );

    test('a save requested during deleteAllGenerated waits and completes '
        'after it, file and rows', () async {
      await service.saveGenerated(_feed, _episode(), _segments);
      store.pauseList = true;
      final all = service.deleteAllGenerated();
      await store.reached.future;
      var saved = false;
      final save = service
          .saveGenerated(_feed, other(), [_seg(0, 'Otro.')])
          .then((ok) => saved = ok);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await store.list()).map((i) => i.guid), ['g1']);
      expect(saved, isFalse);
      store.gate.complete();
      await all;
      await save;
      await service.idle;
      expect(saved, isTrue);
      expect((await store.list()).map((i) => i.guid), ['g2']);
      expect(index.texts(_feed, 'g2'), ['Otro.']);
      expect(index.texts(_feed, 'g1'), isNull);
    });

    test('deleteAllGenerated removes orphan headers and temporary files and '
        'their rows', () async {
      await service.saveGenerated(_feed, _episode(), _segments);
      final generated = Directory('${dir.path}/generated_transcripts');
      File('${generated.path}/${'a' * 32}.json').writeAsStringSync('{}');
      File('${generated.path}/${'b' * 32}.vtt.tmp').writeAsStringSync('x');
      File('${generated.path}/${'c' * 32}.vtt').writeAsStringSync('x');
      File('${generated.path}/notes.txt').writeAsStringSync('mine');
      await service.deleteAllGenerated();
      expect(
        [for (final e in generated.listSync()) e.uri.pathSegments.last],
        ['notes.txt'],
      );
      expect(index.entries, isEmpty);
      expect(index.lines, isEmpty);
    });

    test('saves, deletes and deleteAllGenerated together finish (no '
        'deadlock) and leave file and rows consistent', () async {
      await service.saveGenerated(_feed, _episode(), _segments);
      await Future.wait([
        service.deleteAllGenerated(),
        service.saveGenerated(_feed, other(), [_seg(0, 'Otro.')]),
        service.deleteGenerated(_feed, _episode()),
        service.saveGenerated(_feed, _episode(), _segments),
        service.deleteAllGenerated(),
        service.saveGenerated(_feed, other(), [_seg(0, 'Otro.')]),
      ]).timeout(const Duration(seconds: 20));
      await service.idle;
      // Whatever the order, a file and its rows are there together.
      final kept = (await store.list()).map((i) => i.guid).toSet();
      for (final guid in ['g1', 'g2']) {
        expect(index.texts(_feed, guid) != null, kept.contains(guid));
      }
    });

    test('usage counts the transcripts and their bytes; deleteAllGenerated '
        'removes every file and row', () async {
      expect(
        (await service.generatedUsage()),
        const GeneratedTranscriptsUsage(count: 0, bytes: 0),
      );
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final other = Episode(
        guid: 'g2',
        title: 'Other',
        enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/g2.mp3')),
      );
      await service.saveGenerated(_feed, other, [_seg(0, 'Otro episodio.')]);
      final usage = await service.generatedUsage();
      expect(usage.count, 2);
      expect(usage.bytes, greaterThan(100));
      await service.deleteAllGenerated();
      expect(
        await service.generatedUsage(),
        const GeneratedTranscriptsUsage(count: 0, bytes: 0),
      );
      expect(index.lines, isEmpty);
      expect(index.entries, isEmpty);
      expect(await service.generatedTranscript(_feed, other), isNull);
      expect(
        Directory('${dir.path}/generated_transcripts').listSync(),
        isEmpty,
      );
    });

    test('syncGenerated moves legacy generated companions into the store '
        'once: file gone from the download, rows indexed as generated, a '
        'second run changes nothing', () async {
      markDownloaded();
      await downloads.saveCompanion(
        _feed,
        'g1',
        CompanionKind.transcript,
        _legacyCompanion(_legacyVtt),
      );
      await service.syncGenerated();
      await service.idle;
      expect(downloads.companions, isEmpty);
      final back = await service.generatedTranscript(_feed, _episode());
      expect(back!.segments.single.text, 'Texto antiguo generado.');
      expect(index.texts(_feed, 'g1'), ['Texto antiguo generado.']);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.generated);

      final replaces = index.replaces;
      final listed = await store.list();
      await service.syncGenerated();
      await service.idle;
      expect(index.replaces, replaces);
      expect(await store.list(), hasLength(1));
      expect((await store.list()).single.created, listed.single.created);
    });

    test('syncGenerated never touches a companion that is the feed\'s '
        'transcript', () async {
      markDownloaded();
      final episode = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveForDownload(_feed, episode);
      final before = Uint8List.fromList(downloads.companions.values.single);
      await service.syncGenerated();
      expect(downloads.companions.values.single, before);
      expect(await store.list(), isEmpty);
    });

    test('unsubscribing removes the rows but keeps the file; resubscribing '
        'indexes it again at the next sync', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      index.clear(); // what an unsubscribe does to the index
      expect(await service.generatedTranscript(_feed, _episode()), isNotNull);
      await service.idle;
      // Reading it indexes it again when the podcast is back.
      expect(index.texts(_feed, 'g1'), hasLength(2));

      index.clear();
      await service.syncGenerated();
      await service.idle;
      expect(index.texts(_feed, 'g1'), hasLength(2));
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.generated);
    });

    test('an index failure never loses the file', () async {
      markDownloaded();
      index.failing = true;
      expect(await service.saveGenerated(_feed, _episode(), _segments), isTrue);
      expect(await service.generatedTranscript(_feed, _episode()), isNotNull);
    });
  });

  group('with the real database and download manager', () {
    final now = DateTime.utc(2026, 5, 1, 10);
    late AppDatabase db;
    late Directory dir;
    late Directory storeDir;
    late FakeDownloader downloader;
    late DriftDownloadManager manager;
    late GeneratedTranscriptStore store;
    late TranscriptsService service;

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
      dir = await Directory.systemTemp.createTemp('transcripts_generated');
      storeDir = Directory('${dir.path}/generated_transcripts');
      downloader = FakeDownloader(dir.path);
      manager = DriftDownloadManager(
        db,
        downloader,
        FakePlaybackSettingsRepository(),
        userAgent: 'BlackholeCast/test',
        clock: () => now,
      );
      await manager.start();
      store = GeneratedTranscriptStore(directory: () async => storeDir);
      service = TranscriptsService(
        http: CompanionHttp(
          client: MockClient((request) async => http.Response('', 404)),
          userAgent: 'test',
        ),
        store: manager,
        credentials: FakeCredentialStore(),
        deviceLanguage: () => 'en',
        index: DriftTranscriptIndex(db),
        generated: store,
        downloadedEpisodes: () async => [
          for (final d in await manager.watchAll().first)
            if (d.status == DownloadStatus.downloaded) (d.feedUrl, d.guid),
        ],
        isDownloaded: (feed, guid) async =>
            (await manager.get(feed, guid))?.status ==
            DownloadStatus.downloaded,
      );
    });
    tearDown(() async {
      await service.idle;
      await manager.dispose();
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<void> download(Episode e) async {
      await manager.enqueue(Podcast(feedUrl: _feed, title: 'P'), e);
      final id = downloader.requests
          .lastWhere((r) => r.taskId.startsWith(downloadKeyHash(_feed, e.guid)))
          .taskId;
      await downloader.complete(id);
      await manager.idle;
    }

    Future<int> count(String table) async =>
        (await db.customSelect('SELECT count(*) AS n FROM $table').getSingle())
            .read<int>('n');

    test('deleting the download keeps the generated transcript and its '
        'search rows', () async {
      final e = _episode();
      await download(e);
      expect(await service.saveGenerated(_feed, e, _segments), isTrue);
      await service.idle;
      final lines = await count('transcript_lines');
      expect(lines, greaterThan(0));

      await manager.delete(_feed, 'g1');

      expect(await manager.get(_feed, 'g1'), isNull);
      expect(await count('transcript_lines'), lines);
      expect(await count('transcript_indexed'), 1);
      expect(
        (await db
                .customSelect('SELECT source FROM transcript_indexed')
                .getSingle())
            .read<String>('source'),
        'generated',
      );
      expect(await service.generatedTranscript(_feed, e), isNotNull);
    });

    test('deleting every download keeps it as well', () async {
      final e = _episode();
      await download(e);
      await service.saveGenerated(_feed, e, _segments);
      await service.idle;
      await manager.deleteAll();
      expect(await count('transcript_indexed'), 1);
      expect(await service.generatedTranscript(_feed, e), isNotNull);
    });

    test('an unsubscribe removes the rows, the file stays, and the next '
        'sync indexes it again', () async {
      final e = _episode();
      await download(e);
      await service.saveGenerated(_feed, e, _segments);
      await service.idle;
      await db.unindexTranscripts(normalizeFeedUrl(_feed).toString());
      expect(await count('transcript_lines'), 0);
      expect(await count('transcript_indexed'), 0);
      expect(await store.list(), hasLength(1));

      await service.syncGenerated();
      await service.idle;
      expect(await count('transcript_lines'), greaterThan(0));
      expect(await count('transcript_indexed'), 1);
    });

    test('deleteGenerated removes the file and the rows', () async {
      final e = _episode();
      await download(e);
      await service.saveGenerated(_feed, e, _segments);
      await service.idle;
      await service.deleteGenerated(_feed, e);
      expect(await count('transcript_lines'), 0);
      expect(await count('transcript_indexed'), 0);
      expect(await service.generatedTranscript(_feed, e), isNull);
    });

    test('the migration moves a legacy generated companion out of the '
        'download folder', () async {
      final e = _episode();
      await download(e);
      expect(
        await manager.saveCompanion(
          _feed,
          'g1',
          CompanionKind.transcript,
          _legacyCompanion(_legacyVtt),
        ),
        isTrue,
      );
      await service.syncGenerated();
      await service.idle;
      expect(
        await manager.readCompanion(_feed, 'g1', CompanionKind.transcript),
        isNull,
      );
      expect(
        File(
          '${dir.path}/companions/${companionFileName(_feed, 'g1', CompanionKind.transcript)}',
        ).existsSync(),
        isFalse,
      );
      expect(await service.generatedTranscript(_feed, e), isNotNull);
      // Surviving the deletion of the download that held it.
      await manager.delete(_feed, 'g1');
      expect(await service.generatedTranscript(_feed, e), isNotNull);
      expect(await count('transcript_indexed'), 1);
    });
  });
}
