import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/downloads/download_naming.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/data/transcription/device_storage.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_transcript_index.dart';

/// maintenance-transcription T1 (S2, S3): the generated-transcript store and
/// the migration of legacy companions keep data safe and cost little at
/// start-up.
final _feed = Uri.parse('https://feed.example.com/rss');
final _vtt = Uri.parse('https://feed.example.com/t/g1.vtt');

Episode _episode({List<TranscriptRef> transcripts = const []}) => Episode(
  guid: 'g1',
  title: 'Episode',
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/g1.mp3')),
  transcripts: transcripts,
);

final _segments = [
  const TranscriptSegment(
    start: Duration.zero,
    end: Duration(seconds: 2),
    text: 'Bienvenidos al programa de hoy.',
  ),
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

class _ThrowingStorage implements DeviceStorage {
  @override
  Future<int?> freeSpace(String path) async => null;

  @override
  Future<void> excludeFromBackup(String path) async =>
      throw StateError('platform storage failed');
}

class _TestStore extends GeneratedTranscriptStore {
  _TestStore(Directory dir, {super.storage})
    : super(
        directory: () async => Directory('${dir.path}/generated_transcripts'),
      );

  bool failWrite = false;
  Object? readError;
  int reads = 0;

  @override
  Future<bool> write(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
    String? stamp,
  }) async => failWrite
      ? false
      : super.write(
          feedUrl,
          guid,
          vtt,
          language: language,
          model: model,
          stamp: stamp,
        );

  @override
  Future<Uint8List?> read(Uri feedUrl, String guid) async {
    reads++;
    final error = readError;
    if (error != null) throw error;
    return super.read(feedUrl, guid);
  }
}

void main() {
  late Directory dir;
  late FakeDownloadManager downloads;
  late FakeTranscriptIndex index;
  late List<String> logs;
  late DebugPrintCallback originalDebugPrint;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('transcripts_maintenance');
    downloads = FakeDownloadManager();
    index = FakeTranscriptIndex();
    logs = [];
    originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
  });
  tearDown(() async {
    debugPrint = originalDebugPrint;
    await dir.delete(recursive: true);
  });

  TranscriptsService serviceOver(GeneratedTranscriptStore store) =>
      TranscriptsService(
        http: CompanionHttp(
          client: MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nFrom the feed\n',
                ),
              ),
              200,
            ),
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

  void markDownloaded() => downloads.seed(
    EpisodeDownload(
      feedUrl: _feed,
      guid: 'g1',
      status: DownloadStatus.downloaded,
      createdAt: DateTime.utc(2026, 1, 1),
      attemptId: 'a',
    ),
  );

  Uint8List? companion() => downloads.companions.values.isEmpty
      ? null
      : downloads.companions.values.single;

  group('R3-001: a legacy generated companion is never overwritten before '
      'it was moved', () {
    test('a failed migration, then a feed save, keeps the generated text; '
        'once the store works the save moves it first', () async {
      markDownloaded();
      final legacy = _legacyCompanion(_legacyVtt);
      await downloads.saveCompanion(
        _feed,
        'g1',
        CompanionKind.transcript,
        legacy,
      );
      final store = _TestStore(dir)..failWrite = true;
      final service = serviceOver(store);
      final episode = _episode(
        transcripts: [TranscriptRef(url: _vtt, mimeType: 'text/vtt')],
      );

      await service.syncGenerated();
      await service.saveForDownload(_feed, episode);
      await service.idle;
      expect(companion(), legacy);
      expect(await store.list(), isEmpty);

      store.failWrite = false;
      await service.saveForDownload(_feed, episode);
      await service.idle;
      final back = await service.generatedTranscript(_feed, episode);
      expect(back!.segments.single.text, 'Texto antiguo generado.');
      expect((await service.savedTranscript(_feed, episode))!.url, _vtt);
    });
  });

  group('R4-003: a backup exclusion failure does not fail the save', () {
    test('the transcript is kept and the failure logged', () async {
      final store = _TestStore(dir, storage: _ThrowingStorage());
      final service = serviceOver(store);
      expect(await service.saveGenerated(_feed, _episode(), _segments), isTrue);
      expect(await service.generatedTranscript(_feed, _episode()), isNotNull);
      expect(logs.where((l) => l.contains('StateError')), isNotEmpty);
    });
  });

  group('R4-002: migration failures are logged', () {
    test('with the error type, not the episode', () async {
      markDownloaded();
      await downloads.saveCompanion(
        _feed,
        'g1',
        CompanionKind.transcript,
        _legacyCompanion(_legacyVtt),
      );
      final store = _TestStore(dir)..readError = StateError('boom');
      await serviceOver(store).syncGenerated();
      final line = logs.singleWhere((l) => l.contains('StateError'));
      expect(line, isNot(contains('g1')));
      expect(line, isNot(contains('feed.example.com')));
    });
  });

  group('R4-004: regenerating keeps the pair consistent', () {
    test('a vtt that cannot be written leaves the header of the kept '
        'transcript as it was', () async {
      final store = _TestStore(dir);
      final service = serviceOver(store);
      expect(
        await service.saveGenerated(
          _feed,
          _episode(),
          _segments,
          language: 'es',
        ),
        isTrue,
      );
      final hash = downloadKeyHash(_feed, 'g1');
      Directory('${dir.path}/generated_transcripts/$hash.vtt.tmp').createSync();
      expect(
        await service.saveGenerated(_feed, _episode(), [
          const TranscriptSegment(start: Duration.zero, text: 'Otro texto.'),
        ], language: 'ca'),
        isFalse,
      );
      final kept = (await store.list()).single;
      expect(kept.language, 'es');
      final back = await service.generatedTranscript(_feed, _episode());
      expect(back!.segments.single.text, 'Bienvenidos al programa de hoy.');
    });
  });

  group('R4-001: the migration scan stops once it has finished', () {
    test('a later start does not read the companions again', () async {
      markDownloaded();
      final store = _TestStore(dir);
      await serviceOver(store).syncGenerated();
      final reads = downloads.companionReads;
      expect(reads, greaterThan(0));
      await serviceOver(store).syncGenerated();
      expect(downloads.companionReads, reads);
    });

    test('a failed migration is tried again at the next start', () async {
      markDownloaded();
      await downloads.saveCompanion(
        _feed,
        'g1',
        CompanionKind.transcript,
        _legacyCompanion(_legacyVtt),
      );
      final store = _TestStore(dir)..failWrite = true;
      await serviceOver(store).syncGenerated();
      final reads = downloads.companionReads;
      store.failWrite = false;
      await serviceOver(store).syncGenerated();
      expect(downloads.companionReads, greaterThan(reads));
      expect(downloads.companions, isEmpty);
    });
  });

  group('R4-005: an indexed transcript is not read at start-up', () {
    test('its stamp matches the cheap signature: no .vtt read; changed '
        'bytes are read again', () async {
      final store = _TestStore(dir);
      await serviceOver(store).saveGenerated(_feed, _episode(), _segments);
      final restarted = serviceOver(store);
      store.reads = 0;
      await restarted.syncGenerated();
      await restarted.idle;
      expect(store.reads, 0);

      final vtt = File(
        '${dir.path}/generated_transcripts/${downloadKeyHash(_feed, 'g1')}.vtt',
      );
      vtt.writeAsStringSync(
        '${vtt.readAsStringSync()}\n00:00:03.000 --> 00:00:04.000\nMás.\n',
      );
      await restarted.syncGenerated();
      await restarted.idle;
      expect(store.reads, greaterThan(0));
      expect(index.texts(_feed, 'g1'), contains('Más.'));
    });
  });
}
