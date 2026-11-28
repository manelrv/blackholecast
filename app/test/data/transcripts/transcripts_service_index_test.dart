import 'dart:convert';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_transcript_index.dart';

/// T1 of `odd/tasks/transcripts.md` (S4): what the transcript service writes
/// to the search index, and when.
final _feed = Uri.parse('https://feed.example.com/rss');
final _vtt = Uri.parse('https://feed.example.com/t/g1.vtt');
final _srt = Uri.parse('https://feed.example.com/t/g1.srt');

String vttBody(String text) =>
    'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n$text\n';

TranscriptRef _vttRef() => TranscriptRef(url: _vtt, mimeType: 'text/vtt');
TranscriptRef _srtRef() =>
    TranscriptRef(url: _srt, mimeType: 'application/x-subrip');

Episode _episode({String guid = 'g1', List<TranscriptRef>? transcripts}) =>
    Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/$guid.mp3')),
      transcripts: transcripts ?? [_vttRef(), _srtRef()],
    );

void main() {
  late FakeDownloadManager downloads;
  late FakeTranscriptIndex index;
  late List<Uri> requested;
  late String vtt;
  late List<TranscriptsService> built;

  TranscriptsService build({
    Future<Uint8List> Function(Uri url)? body,
    int? declaredLength,
  }) {
    final client = MockClient.streaming((request, _) async {
      requested.add(request.url);
      if (body != null) {
        final bytes = await body(request.url);
        return http.StreamedResponse(
          Stream.value(bytes),
          200,
          contentLength: declaredLength,
        );
      }
      final text = request.url == _srt
          ? '1\n00:00:05,000 --> 00:00:06,000\nFrom SRT\n'
          : vtt;
      return http.StreamedResponse(Stream.value(utf8.encode(text)), 200);
    });
    final service = TranscriptsService(
      http: CompanionHttp(client: client, userAgent: 'test'),
      store: downloads,
      credentials: FakeCredentialStore(),
      deviceLanguage: () => 'en',
      index: index,
      isDownloaded: (feed, guid) async =>
          (await downloads.get(feed, guid))?.status ==
          DownloadStatus.downloaded,
    );
    built.add(service);
    return service;
  }

  Future<void> settle() async {
    for (final s in built) {
      await s.idle;
    }
  }

  void markDownloaded(String guid) => downloads.seed(
    EpisodeDownload(
      feedUrl: _feed,
      guid: guid,
      status: DownloadStatus.downloaded,
      createdAt: DateTime.utc(2026, 1, 1),
      attemptId: 'a',
    ),
  );

  setUp(() {
    downloads = FakeDownloadManager();
    index = FakeTranscriptIndex();
    requested = [];
    built = [];
    vtt = vttBody('Hola mundo');
  });

  test('a transcript saved with the download is indexed', () async {
    markDownloaded('g1');
    await build().saveForDownload(_feed, _episode());
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    expect(
      index.lines[(_feed, 'g1')]!.single.start,
      const Duration(seconds: 1),
    );
  });

  test('an episode that is not downloaded is not indexed by a save', () async {
    await build().saveForDownload(_feed, _episode());
    expect(index.lines, isEmpty);
    expect(index.replaces, 0);
  });

  test('a file with no text is not indexed', () async {
    markDownloaded('g1');
    vtt = 'WEBVTT\n';
    await build().saveForDownload(_feed, _episode(transcripts: [_vttRef()]));
    expect(index.replaces, 0);
  });

  test('a transcript opened for a streamed episode is indexed, the answer '
      'does not wait for the index', () async {
    final episode = _episode();
    final result = await build().load(_feed, episode, episode.transcripts[0]);
    expect(result!.segments.single.text, 'Hola mundo');
    await settle();
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    // Streamed: nothing is saved beside a download.
    expect(downloads.companions, isEmpty);
  });

  test(
    'opening another file replaces the lines of a streamed episode',
    () async {
      final episode = _episode();
      final service = build();
      await service.load(_feed, episode, episode.transcripts[0]);
      await settle();
      await service.load(_feed, episode, episode.transcripts[1]);
      await settle();
      expect(index.texts(_feed, 'g1'), ['From SRT']);
    },
  );

  test('re-saving a download replaces the lines, never adds to them', () async {
    markDownloaded('g1');
    await build().saveForDownload(_feed, _episode(transcripts: [_vttRef()]));
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    // The feed no longer lists that file: the preferred one replaces it.
    vtt = vttBody('Otro texto');
    final other = TranscriptRef(
      url: Uri.parse('https://feed.example.com/t/new.vtt'),
      mimeType: 'text/vtt',
    );
    await build().saveForDownload(_feed, _episode(transcripts: [other]));
    expect(index.texts(_feed, 'g1'), ['Otro texto']);
  });

  test('when a transcript is saved, opening another file leaves the index '
      'alone', () async {
    markDownloaded('g1');
    final episode = _episode();
    await build().saveForDownload(_feed, episode);
    final before = index.replaces;
    await build().load(_feed, episode, episode.transcripts[1]);
    await settle();
    expect(index.replaces, before);
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
  });

  test('a transcript saved before the index existed is indexed once, from '
      'the saved copy, with no request', () async {
    markDownloaded('g1');
    await build().saveForDownload(_feed, _episode());
    index.lines.clear();
    requested.clear();
    final service = build();
    await service.saveForDownload(_feed, _episode());
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    expect(requested, isEmpty);
    // The next run finds lines and does not parse or write again.
    final writes = index.replaces;
    await service.saveForDownload(_feed, _episode());
    expect(index.replaces, writes);
  });

  test('opening the saved copy fills in missing lines only', () async {
    markDownloaded('g1');
    final episode = _episode();
    await build().saveForDownload(_feed, episode);
    index.lines.clear();
    await build().load(_feed, episode, episode.transcripts[0]);
    await settle();
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    final writes = index.replaces;
    await build().load(_feed, episode, episode.transcripts[0]);
    await settle();
    expect(index.replaces, writes);
  });

  test(
    'deleting the download keeps the lines of the text that is known',
    () async {
      markDownloaded('g1');
      await build().saveForDownload(_feed, _episode());
      downloads.companions.clear(); // what deleting the audio does to the file
      expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    },
  );

  test('a file over the 5 MiB cap is neither read nor indexed', () async {
    final episode = _episode(transcripts: [_vttRef()]);
    final service = build(
      body: (_) async => Uint8List(transcriptMaxBytes + 1),
      declaredLength: transcriptMaxBytes + 1,
    );
    expect(await service.load(_feed, episode, episode.transcripts[0]), isNull);
    markDownloaded('g1');
    await service.saveForDownload(_feed, episode);
    await settle();
    expect(index.replaces, 0);
    expect(downloads.companions, isEmpty);
  });

  test('an index that fails never breaks the transcript', () async {
    index.failing = true;
    final episode = _episode();
    final result = await build().load(_feed, episode, episode.transcripts[0]);
    await settle();
    expect(result!.segments.single.text, 'Hola mundo');
    markDownloaded('g1');
    await build().saveForDownload(_feed, episode);
    expect(downloads.companions, isNotEmpty);
  });

  test('a service without an index works as before', () async {
    final service = TranscriptsService(
      http: CompanionHttp(
        client: MockClient.streaming(
          (_, _) async =>
              http.StreamedResponse(Stream.value(utf8.encode(vtt)), 200),
        ),
        userAgent: 'test',
      ),
      store: downloads,
      deviceLanguage: () => 'en',
    );
    final episode = _episode();
    expect(
      (await service.load(
        _feed,
        episode,
        episode.transcripts[0],
      ))!.segments.single.text,
      'Hola mundo',
    );
  });
}
