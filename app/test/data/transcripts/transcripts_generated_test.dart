import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/podcast.dart';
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

/// T4 (S4, S7): a transcript generated on the device is saved beside the
/// download as WebVTT marked as generated, indexed as the download's, found
/// again by `generatedTranscript`, and yields to the feed's transcript.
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

void main() {
  group('with the in-memory store', () {
    late FakeDownloadManager downloads;
    late FakeTranscriptIndex index;
    late String feedBody;
    late TranscriptsService service;

    setUp(() {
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
        isDownloaded: (feed, guid) async =>
            (await downloads.get(feed, guid))?.status ==
            DownloadStatus.downloaded,
      );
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

    test('saves a WebVTT companion marked as generated, with the cues of '
        'the segments', () async {
      markDownloaded();
      expect(await service.saveGenerated(_feed, _episode(), _segments), isTrue);
      final file = downloads.companions.values.single;
      final newline = file.indexOf(0x0A);
      final header = jsonDecode(
        utf8.decode(file.sublist(0, newline)),
      ) as Map<String, dynamic>;
      expect(header['v'], 1);
      expect(header['mime'], 'text/vtt');
      expect(header['generated'], isTrue);
      final body = utf8.decode(file.sublist(newline + 1));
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

    test('it is indexed with source download, so deleting the download '
        'deletes it', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      await service.idle;
      expect(index.texts(_feed, 'g1'), [
        'Bienvenidos al programa de hoy.',
        'Seguimos con la segunda parte.',
      ]);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
      expect(
        index.lines[(_feed, 'g1')]!.last.start,
        const Duration(minutes: 5),
      );
    });

    test('reading it does not mark its lines as opened (S7)', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      await service.generatedTranscript(_feed, _episode());
      await service.idle;
      expect(index.marks, 0);
      expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
    });

    test('generating again replaces the lines, never adds to them', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      await service.saveGenerated(_feed, _episode(), [_seg(0, 'Solo esto.')]);
      expect(index.texts(_feed, 'g1'), ['Solo esto.']);
      final back = await service.generatedTranscript(_feed, _episode());
      expect(back!.segments.length, 1);
    });

    test(
      'an episode that is not downloaded saves and indexes nothing',
      () async {
        expect(
          await service.saveGenerated(_feed, _episode(), _segments),
          isFalse,
        );
        expect(downloads.companions, isEmpty);
        expect(index.lines, isEmpty);
        expect(await service.generatedTranscript(_feed, _episode()), isNull);
      },
    );

    test('no text is not saved', () async {
      markDownloaded();
      expect(await service.saveGenerated(_feed, _episode(), const []), isFalse);
      expect(
        await service.saveGenerated(_feed, _episode(), [_seg(0, '   ')]),
        isFalse,
      );
      expect(downloads.companions, isEmpty);
    });

    test('a transcript too large for the cap is not saved', () async {
      markDownloaded();
      final big = [for (var i = 0; i < 40000; i++) _seg(i * 1000, 'x' * 150)];
      expect(await service.saveGenerated(_feed, _episode(), big), isFalse);
      expect(downloads.companions, isEmpty);
    });

    test('a transcript saved from the feed is never replaced by a generated '
        'one', () async {
      markDownloaded();
      final episode = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveForDownload(_feed, episode);
      final before = Uint8List.fromList(downloads.companions.values.single);
      expect(await service.saveGenerated(_feed, episode, _segments), isFalse);
      expect(downloads.companions.values.single, before);
      expect(await service.generatedTranscript(_feed, episode), isNull);
      expect(index.texts(_feed, 'g1'), ['From the feed']);
    });

    test('the feed\'s transcript wins when it appears later: saveForDownload '
        'replaces the generated one, file and lines', () async {
      markDownloaded();
      await service.saveGenerated(_feed, _episode(), _segments);
      final later = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveForDownload(_feed, later);
      expect(await service.generatedTranscript(_feed, later), isNull);
      expect(index.texts(_feed, 'g1'), ['From the feed']);
      expect((await service.savedTranscript(_feed, later))!.url, _vtt);
    });

    test('opening a feed file while a generated one is saved changes '
        'nothing', () async {
      markDownloaded();
      final episode = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );
      await service.saveGenerated(_feed, _episode(), _segments);
      final before = Uint8List.fromList(downloads.companions.values.single);
      final opened = await service.load(_feed, episode, episode.transcripts[0]);
      await service.idle;
      expect(opened!.segments.single.text, 'From the feed');
      expect(downloads.companions.values.single, before);
      expect(
        index.texts(_feed, 'g1')!.first,
        'Bienvenidos al programa de hoy.',
      );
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

    test(
      'a saved file claiming to be generated but not WebVTT is ignored',
      () async {
        markDownloaded();
        await downloads.saveCompanion(_feed, 'g1', CompanionKind.transcript, [
          ...utf8.encode(
            jsonEncode({
              'v': 1,
              'url': 'https://x.invalid/t.txt',
              'mime': 'text/plain',
              'generated': true,
            }),
          ),
          0x0A,
          ...utf8.encode('plain'),
        ]);
        expect(await service.generatedTranscript(_feed, _episode()), isNull);
      },
    );
  });

  group('with the real database and download manager (S7)', () {
    final now = DateTime.utc(2026, 5, 1, 10);
    late AppDatabase db;
    late Directory dir;
    late FakeDownloader downloader;
    late DriftDownloadManager manager;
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
      downloader = FakeDownloader(dir.path);
      manager = DriftDownloadManager(
        db,
        downloader,
        FakePlaybackSettingsRepository(),
        userAgent: 'BlackholeCast/test',
        clock: () => now,
      );
      await manager.start();
      service = TranscriptsService(
        http: CompanionHttp(
          client: MockClient((request) async => http.Response('', 404)),
          userAgent: 'test',
        ),
        store: manager,
        credentials: FakeCredentialStore(),
        deviceLanguage: () => 'en',
        index: DriftTranscriptIndex(db),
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

    test('deleting the download removes the generated transcript and its '
        'index rows', () async {
      final e = _episode();
      await download(e);
      expect(await service.saveGenerated(_feed, e, _segments), isTrue);
      await service.idle;
      expect(await count('transcript_lines'), greaterThan(0));
      expect(await count('transcript_indexed'), 1);
      expect(await service.generatedTranscript(_feed, e), isNotNull);

      await manager.delete(_feed, 'g1');

      expect(await manager.get(_feed, 'g1'), isNull);
      expect(await count('transcript_lines'), 0);
      expect(await count('transcript_indexed'), 0);
      expect(await service.generatedTranscript(_feed, e), isNull);
      expect(
        await manager.readCompanion(_feed, 'g1', CompanionKind.transcript),
        isNull,
      );
    });

    test('opening the generated transcript in the sheet does not make its '
        'lines survive the deletion', () async {
      final e = _episode();
      await download(e);
      await service.saveGenerated(_feed, e, _segments);
      await service.generatedTranscript(_feed, e);
      await service.idle;
      await manager.delete(_feed, 'g1');
      expect(await count('transcript_lines'), 0);
      expect(await count('transcript_indexed'), 0);
    });
  });
}
