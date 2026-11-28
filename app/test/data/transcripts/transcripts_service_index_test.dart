import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/data/transcripts/transcript_parsers.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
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
  late int parses;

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
      parse: (bytes, format) async {
        parses++;
        return parseTranscript(bytes, format);
      },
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
    parses = 0;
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
    index.clear();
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
    index.clear();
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

  Future<void> saveRaw(Uri url, String mime, String body) =>
      downloads.saveCompanion(_feed, 'g1', CompanionKind.transcript, [
        ...utf8.encode(
          jsonEncode({'v': 1, 'url': url.toString(), 'mime': mime}),
        ),
        0x0A,
        ...utf8.encode(body),
      ]);

  test('the source of the rows is recorded: download, opened, and a saved '
      'copy the listener opens becomes opened', () async {
    markDownloaded('g1');
    final episode = _episode();
    await build().saveForDownload(_feed, episode);
    expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
    expect(index.entryOf(_feed, 'g1')!.lineCount, 1);
    // Another file opened while a transcript is saved: nothing changes.
    await build().load(_feed, episode, episode.transcripts[1]);
    await settle();
    expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
    // The saved one opened: the lines stay, but now they are known to the
    // listener.
    final replaces = index.replaces;
    await build().load(_feed, episode, episode.transcripts[0]);
    await settle();
    expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.opened);
    expect(index.replaces, replaces);
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    // A streamed episode: opened.
    final other = _episode(guid: 'g2');
    await build().load(_feed, other, other.transcripts[0]);
    await settle();
    expect(index.entryOf(_feed, 'g2')!.source, TranscriptSource.opened);
  });

  test('a saved file with no lines is recorded and not parsed again; a '
      'changed saved file is tried again', () async {
    markDownloaded('g1');
    final episode = _episode(transcripts: [_vttRef()]);
    await saveRaw(_vtt, 'text/vtt', 'WEBVTT\n');
    await build().saveForDownload(_feed, episode);
    expect(index.entryOf(_feed, 'g1')!.lineCount, 0);
    expect(index.lines, isEmpty);
    expect(parses, 1);
    // Every later start-up: one lookup, no parse, no write.
    final replaces = index.replaces;
    await build().saveForDownload(_feed, episode);
    await build().saveForDownload(_feed, episode);
    expect(parses, 1);
    expect(index.replaces, replaces);
    // The same URL with other bytes: tried again.
    await saveRaw(
      _vtt,
      'text/vtt',
      'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nNuevo\n',
    );
    await build().saveForDownload(_feed, episode);
    expect(parses, 2);
    expect(index.texts(_feed, 'g1'), ['Nuevo']);
    expect(index.entryOf(_feed, 'g1')!.lineCount, 1);
    // Another URL, even with the same bytes: tried again.
    await saveRaw(
      _srt,
      'application/x-subrip',
      '1\n00:00:05,000 --> 00:00:06,000\nFrom SRT\n',
    );
    await build().saveForDownload(_feed, _episode(transcripts: [_srtRef()]));
    expect(index.texts(_feed, 'g1'), ['From SRT']);
  });

  test('a late sheet fetch of another file never replaces the rows of the '
      'transcript saved with the download', () async {
    markDownloaded('g1');
    final gate = Completer<void>();
    final service = build(
      body: (url) async {
        if (url == _srt) await gate.future;
        return Uint8List.fromList(
          utf8.encode(
            url == _srt ? '1\n00:00:05,000 --> 00:00:06,000\nFrom SRT\n' : vtt,
          ),
        );
      },
    );
    final episode = _episode();
    // The sheet asks for the alternate file; its answer is held.
    final late = service.load(_feed, episode, episode.transcripts[1]);
    await pumpEventQueue();
    await service.saveForDownload(_feed, episode);
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    gate.complete();
    expect((await late)!.segments.single.text, 'From SRT');
    await settle();
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
    expect((await service.savedTranscript(_feed, episode))!.url, _vtt);
  });

  test('reopening a cached file of a streamed episode replaces the rows with '
      'the file opened last', () async {
    final episode = _episode();
    final service = build();
    await service.load(_feed, episode, episode.transcripts[0]); // A
    await service.load(_feed, episode, episode.transcripts[1]); // B
    await settle();
    expect(index.texts(_feed, 'g1'), ['From SRT']);
    await service.load(_feed, episode, episode.transcripts[0]); // A, cached
    await settle();
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    // Opening the file whose rows are there writes nothing.
    final replaces = index.replaces;
    await service.load(_feed, episode, episode.transcripts[0]);
    await settle();
    expect(index.replaces, replaces);
  });

  test('a streamed file opened when the episode is downloaded later: the '
      'saved transcript takes over the rows', () async {
    final episode = _episode();
    await build().load(_feed, episode, episode.transcripts[1]); // SRT, streamed
    await settle();
    expect(index.texts(_feed, 'g1'), ['From SRT']);
    markDownloaded('g1');
    await build().saveForDownload(_feed, episode); // saves the VTT
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.download);
  });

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
  test('the stamp is a digest: no URL text is stored, and an old-format '
      'stamp triggers exactly one re-index (R1-003)', () async {
    markDownloaded('g1');
    final episode = _episode(transcripts: [_vttRef()]);
    await saveRaw(_vtt, 'text/vtt', vtt);
    // What an earlier version stored: the raw URL (signed query included).
    index.entries[(_feed, 'g1')] = TranscriptIndexEntry(
      TranscriptSource.download,
      1,
      '1|$_vtt?sig=secret|1a2b3c4d',
    );
    await build().saveForDownload(_feed, episode);
    expect(index.replaces, 1);
    final stamp = index.entryOf(_feed, 'g1')!.stamp;
    expect(stamp, isNotEmpty);
    expect(stamp, isNot(contains('feed.example.com')));
    expect(stamp, isNot(contains('http')));
    expect(stamp, isNot(contains('sig=secret')));
    // The new stamp is recognised: no further write, no parse.
    final parsed = parses;
    await build().saveForDownload(_feed, episode);
    await build().saveForDownload(_feed, episode);
    expect(index.replaces, 1);
    expect(parses, parsed);
    // A streamed file's stamp is a digest too.
    await build().load(_feed, _episode(guid: 'g9'), _vttRef());
    await settle();
    expect(index.entryOf(_feed, 'g9')!.stamp, isNot(contains('feed.example')));
    // Another URL with the same bytes is another stamp.
    final other = Uri.parse('https://feed.example.com/t/other.vtt');
    await saveRaw(other, 'text/vtt', vtt);
    await build().saveForDownload(
      _feed,
      _episode(
        transcripts: [TranscriptRef(url: other, mimeType: 'text/vtt')],
      ),
    );
    expect(index.replaces, 3);
    expect(index.entryOf(_feed, 'g1')!.stamp, isNot(stamp));
  });

  test('the start-up pass reads each saved transcript once (R4-003)', () async {
    markDownloaded('g1');
    final episode = _episode(transcripts: [_vttRef()]);
    await saveRaw(_vtt, 'text/vtt', vtt);
    // Nothing indexed yet: the saved copy is indexed from one read.
    downloads.companionReads = 0;
    await build().saveForDownload(_feed, episode);
    expect(index.texts(_feed, 'g1'), ['Hola mundo']);
    expect(downloads.companionReads, 1);
    // Already indexed: still one read, no parse, no write.
    downloads.companionReads = 0;
    final replaces = index.replaces;
    await build().saveForDownload(_feed, episode);
    expect(downloads.companionReads, 1);
    expect(index.replaces, replaces);
  });

  test('the start-up pass keeps an opened transcript opened when only the '
      'stamp format changed (R1-001)', () async {
    markDownloaded('g1');
    final episode = _episode(transcripts: [_vttRef()]);
    await saveRaw(_vtt, 'text/vtt', vtt);
    index.entries[(_feed, 'g1')] = TranscriptIndexEntry(
      TranscriptSource.opened,
      1,
      '1|$_vtt|${_fnv(utf8.encode(vtt)).toRadixString(16)}',
    );
    await build().saveForDownload(_feed, episode);
    expect(index.entryOf(_feed, 'g1')!.source, TranscriptSource.opened);
  });
}

/// The old stamp's fingerprint (FNV-1a; bodies under 512 bytes only).
int _fnv(List<int> body) {
  var hash = 0x811c9dc5;
  for (final b in [
    ...[0, 8, 16, 24].map((s) => (body.length >> s) & 0xFF),
    ...body,
    for (var i = 0; i < body.length; i++) ...[
      body[i],
      body[body.length - 1 - i],
    ],
  ]) {
    hash = ((hash ^ b) * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}
