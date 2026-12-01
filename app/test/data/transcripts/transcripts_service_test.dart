import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/data/transcripts/transcript_parsers.dart';
import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';

final _feed = Uri.parse('https://feed.example.com/rss');
final _vtt = Uri.parse('https://feed.example.com/t/g1.vtt');
final _srt = Uri.parse('https://feed.example.com/t/g1.srt');
final _es = Uri.parse('https://feed.example.com/t/g1.es.vtt');

String vttBody(String text) =>
    'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n$text\n';

const _srtBody = '1\n00:00:05,000 --> 00:00:06,000\nFrom SRT\n';

TranscriptRef _ref(Uri url, String mime, {String? language}) =>
    TranscriptRef(url: url, mimeType: mime, language: language);

Episode _episode({List<TranscriptRef>? transcripts, String guid = 'g1'}) =>
    Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/$guid.mp3')),
      transcripts:
          transcripts ??
          [_ref(_vtt, 'text/vtt'), _ref(_srt, 'application/x-subrip')],
    );

class _Server {
  _Server(this.handler);

  final FutureOr<http.StreamedResponse> Function(http.BaseRequest request)
  handler;
  final requests = <http.BaseRequest>[];

  late final client = MockClient.streaming((request, _) async {
    requests.add(request);
    return handler(request);
  });

  static http.StreamedResponse reply(
    int status,
    List<int> body, {
    Map<String, String> headers = const {},
  }) => http.StreamedResponse(Stream.value(body), status, headers: headers);

  static _Server standard({String vtt = 'Hello'}) => _Server((request) {
    if (request.url == _srt) return reply(200, utf8.encode(_srtBody));
    return reply(200, utf8.encode(vttBody(vtt)));
  });
}

void main() {
  late FakeDownloadManager downloads;
  late FakeCredentialStore credentials;

  final built = <TranscriptsService>[];

  TranscriptsService build(
    _Server server, {
    String language = 'en',
    int cacheSize = 8,
    EpisodeCompanionStore? store,
    Future<bool> Function(Uri feedUrl, String guid)? isDownloaded,
    Future<Transcript> Function(Uint8List bytes, TranscriptFormat format)?
    parse,
  }) {
    final service = TranscriptsService(
      http: CompanionHttp(client: server.client, userAgent: 'BlackholeCast/t'),
      store: store ?? downloads,
      credentials: credentials,
      deviceLanguage: () => language,
      cacheSize: cacheSize,
      isDownloaded: isDownloaded,
      parse: parse,
    );
    built.add(service);
    return service;
  }

  /// Waits for the background saves of every service built so far.
  Future<void> settle() async {
    for (final service in built) {
      await service.idle;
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

  Uint8List? saved(String guid) =>
      downloads.companions[(
        normalizeFeedUrl(_feed),
        guid,
        CompanionKind.transcript,
      )];

  setUp(() {
    built.clear();
    downloads = FakeDownloadManager();
    credentials = FakeCredentialStore();
  });

  test(
    'the transcript kind allows the 5 MiB of the transcript plus its header',
    () {
      expect(transcriptMaxBytes, 5 * 1024 * 1024);
      expect(
        CompanionKind.transcript.maxBytes,
        greaterThan(transcriptMaxBytes),
      );
      expect(
        CompanionKind.transcript.fileSuffix,
        isNot(CompanionKind.chapters.fileSuffix),
      );
    },
  );

  group('loading', () {
    test(
      'fetches the chosen file with the app User-Agent and parses it',
      () async {
        final server = _Server.standard();
        final episode = _episode();
        final result = await build(server)
            .load(_feed, episode, episode.transcripts[1]);
        expect(result!.synced, isTrue);
        expect(result.segments.single.text, 'From SRT');
        expect(server.requests.single.url, _srt);
        expect(server.requests.single.headers['User-Agent'], 'BlackholeCast/t');
      },
    );

    test('HTML is static', () async {
      final server = _Server(
        (_) => _Server.reply(200, utf8.encode('<p>Hi &amp; bye</p>')),
      );
      final ref = _ref(
        Uri.parse('https://feed.example.com/t.html'),
        'text/html',
      );
      final result = await build(server)
          .load(_feed, _episode(transcripts: [ref]), ref);
      expect(result!.synced, isFalse);
      expect(result.segments.single.text, 'Hi & bye');
    });

    test('the feed login goes only to the feed origin', () async {
      credentials.seed(
        _feed,
        const FeedCredentials(username: 'u', password: 'p'),
      );
      final same = _Server.standard();
      final episode = _episode();
      await build(same).load(_feed, episode, episode.transcripts[0]);
      expect(
        same.requests.single.headers['Authorization'],
        'Basic ${base64.encode(utf8.encode('u:p'))}',
      );

      final other = _Server.standard();
      final foreign = _ref(
        Uri.parse('https://cdn.example.org/a.vtt'),
        'text/vtt',
      );
      await build(other).load(_feed, _episode(transcripts: [foreign]), foreign);
      expect(
        other.requests.single.headers.containsKey('Authorization'),
        isFalse,
      );
    });

    test('a redirect to another host does not carry the login', () async {
      credentials.seed(
        _feed,
        const FeedCredentials(username: 'u', password: 'p'),
      );
      final server = _Server((request) {
        if (request.url.host == 'feed.example.com') {
          return _Server.reply(
            302,
            const [],
            headers: {'location': 'https://cdn.example.org/a.vtt'},
          );
        }
        return _Server.reply(200, utf8.encode(vttBody('moved')));
      });
      final episode = _episode();
      final result = await build(server)
          .load(_feed, episode, episode.transcripts[0]);
      expect(result!.segments.single.text, 'moved');
      expect(server.requests[0].headers['Authorization'], isNotNull);
      expect(server.requests[1].headers.containsKey('Authorization'), isFalse);
    });

    test(
      'over 5 MiB is refused, declared or streamed; exactly 5 MiB is read',
      () async {
        final episode = _episode();
        final declared = _Server(
          (_) => http.StreamedResponse(
            Stream.value(utf8.encode(vttBody('x'))),
            200,
            contentLength: transcriptMaxBytes + 1,
          ),
        );
        expect(
          await build(declared).load(_feed, episode, episode.transcripts[0]),
          isNull,
        );
        final streamed = _Server(
          (_) => http.StreamedResponse(
            Stream.fromIterable([Uint8List(transcriptMaxBytes), Uint8List(1)]),
            200,
          ),
        );
        expect(
          await build(streamed).load(_feed, episode, episode.transcripts[0]),
          isNull,
        );
        final head = utf8.encode(
          'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nbig\n\n',
        );
        final exact = Uint8List(transcriptMaxBytes)..setAll(0, head);
        final fits = _Server((_) => _Server.reply(200, exact));
        final result = await build(fits)
            .load(_feed, episode, episode.transcripts[0]);
        expect(result!.segments.single.text, 'big');
      },
    );

    test(
      'a failure is null and not remembered; an empty file is empty',
      () async {
        var fail = true;
        final server = _Server(
          (_) => fail
              ? _Server.reply(500, const [])
              : _Server.reply(200, utf8.encode(vttBody('ok'))),
        );
        final service = build(server);
        final episode = _episode();
        expect(
          await service.load(_feed, episode, episode.transcripts[0]),
          isNull,
        );
        fail = false;
        expect(
          (await service.load(
            _feed,
            episode,
            episode.transcripts[0],
          ))!.segments,
          hasLength(1),
        );

        final empty = _Server(
          (_) => _Server.reply(200, utf8.encode('WEBVTT\n')),
        );
        final result = await build(empty)
            .load(_feed, episode, episode.transcripts[0]);
        expect(result, isNotNull);
        expect(result!.segments, isEmpty);

        final throwing = _Server((_) => throw http.ClientException('down'));
        expect(
          await build(throwing).load(_feed, episode, episode.transcripts[0]),
          isNull,
        );
      },
    );

    test(
      'is cached in memory, per file; failures and empties are not',
      () async {
        final server = _Server.standard();
        final service = build(server);
        final episode = _episode();
        await service.load(_feed, episode, episode.transcripts[0]);
        await service.load(_feed, episode, episode.transcripts[0]);
        expect(server.requests, hasLength(1));
        await service.load(_feed, episode, episode.transcripts[1]);
        expect(server.requests, hasLength(2));
      },
    );

    test('keeps only the most recent files', () async {
      final server = _Server.standard();
      final service = build(server, cacheSize: 1);
      final episode = _episode();
      await service.load(_feed, episode, episode.transcripts[0]);
      await service.load(_feed, episode, episode.transcripts[1]);
      await service.load(_feed, episode, episode.transcripts[0]);
      expect(server.requests, hasLength(3));
    });

    test('loads of one file in flight share one request', () async {
      final gate = Completer<void>();
      final server = _Server((_) async {
        await gate.future;
        return _Server.reply(200, utf8.encode(vttBody('one')));
      });
      final service = build(server);
      final episode = _episode();
      final a = service.load(_feed, episode, episode.transcripts[0]);
      final b = service.load(_feed, episode, episode.transcripts[0]);
      gate.complete();
      expect((await a)!.segments, hasLength(1));
      expect((await b)!.segments, hasLength(1));
      expect(server.requests, hasLength(1));
    });

    test(
      'a file that is not a transcript format is null with no request',
      () async {
        final server = _Server.standard();
        final pdf = _ref(
          Uri.parse('https://feed.example.com/a.pdf'),
          'application/pdf',
        );
        expect(
          await build(server).load(_feed, _episode(transcripts: [pdf]), pdf),
          isNull,
        );
        expect(server.requests, isEmpty);
      },
    );
  });

  group('saved with the download', () {
    test(
      'saveForDownload keeps the best transcript for the device language',
      () async {
        markDownloaded('g1');
        final server = _Server.standard();
        final episode = _episode(
          transcripts: [
            _ref(_vtt, 'text/vtt', language: 'en'),
            _ref(_es, 'text/vtt', language: 'es'),
          ],
        );
        await build(server, language: 'es-ES').saveForDownload(_feed, episode);
        expect(server.requests.single.url, _es);
        expect(saved('g1'), isNotNull);
        expect(
          saved('g1')!.length,
          lessThanOrEqualTo(CompanionKind.transcript.maxBytes),
        );
      },
    );

    test('a saved transcript works offline and beats the cache', () async {
      final episode = _episode();
      final streamed = _Server.standard(vtt: 'streamed');
      final service = build(streamed);
      // Streaming first: cached.
      expect(
        (await service.load(
          _feed,
          episode,
          episode.transcripts[0],
        ))!.segments.single.text,
        'streamed',
      );
      await settle(); // its background save is refused: not downloaded yet
      // The episode gets downloaded and its transcript saved (newer content).
      markDownloaded('g1');
      final fresh = _Server.standard(vtt: 'saved');
      await build(fresh).saveForDownload(_feed, episode);
      final offline = _Server((_) => throw http.ClientException('offline'));
      // Same service object (cache holds "streamed"): the companion wins.
      final again = TranscriptsService(
        http: CompanionHttp(client: offline.client, userAgent: 'x'),
        store: downloads,
        deviceLanguage: () => 'en',
      );
      expect(
        (await again.load(
          _feed,
          episode,
          episode.transcripts[0],
        ))!.segments.single.text,
        'saved',
      );
      expect(offline.requests, isEmpty);
      expect(
        (await service.load(
          _feed,
          episode,
          episode.transcripts[0],
        ))!.segments.single.text,
        'saved',
      );
    });

    test(
      'a saved file for another transcript of the episode does not stand in',
      () async {
        markDownloaded('g1');
        final episode = _episode();
        await build(_Server.standard()).saveForDownload(_feed, episode);
        final server = _Server.standard();
        final result = await build(server)
            .load(_feed, episode, episode.transcripts[1]);
        expect(result!.segments.single.text, 'From SRT');
        expect(server.requests.single.url, _srt);
      },
    );

    test('saveForDownload does nothing when one is already saved', () async {
      markDownloaded('g1');
      final episode = _episode();
      await build(_Server.standard()).saveForDownload(_feed, episode);
      final server = _Server.standard(vtt: 'other');
      await build(server).saveForDownload(_feed, episode);
      expect(server.requests, isEmpty);
    });

    test(
      'saveForDownload tries the next transcript when the best fails',
      () async {
        markDownloaded('g1');
        final server = _Server((request) {
          if (request.url == _vtt) return _Server.reply(404, const []);
          return _Server.reply(200, utf8.encode(_srtBody));
        });
        await build(server).saveForDownload(_feed, _episode());
        expect(server.requests.map((r) => r.url), [_vtt, _srt]);
        final result = await build(
          _Server((_) => throw http.ClientException('offline')),
        ).load(_feed, _episode(), _episode().transcripts[1]);
        expect(result!.segments.single.text, 'From SRT');
      },
    );

    test('nothing is saved for an episode that is not downloaded, is empty or has no transcript', () async {
      final episode = _episode();
      await build(_Server.standard()).saveForDownload(_feed, episode);
      expect(downloads.companions, isEmpty);

      markDownloaded('g1');
      final empty = _Server((_) => _Server.reply(200, utf8.encode('WEBVTT\n')));
      await build(empty).saveForDownload(_feed, episode);
      expect(downloads.companions, isEmpty);

      final none = _Server.standard();
      await build(none).saveForDownload(_feed, _episode(transcripts: const []));
      expect(none.requests, isEmpty);
    });

    test('loading a downloaded episode that has none saved saves it', () async {
      markDownloaded('g1');
      final episode = _episode();
      await build(_Server.standard())
          .load(_feed, episode, episode.transcripts[0]);
      await settle();
      expect(saved('g1'), isNotNull);
    });

    test('a damaged saved file is ignored and replaced', () async {
      markDownloaded('g1');
      downloads.companions[(
        normalizeFeedUrl(_feed),
        'g1',
        CompanionKind.transcript,
      )] = Uint8List.fromList([
        1,
        2,
        3,
      ]);
      final episode = _episode();
      final server = _Server.standard(vtt: 'fresh');
      final result = await build(server)
          .load(_feed, episode, episode.transcripts[0]);
      expect(result!.segments.single.text, 'fresh');
      expect(server.requests, hasLength(1));
      await settle();
      final offline = _Server((_) => throw http.ClientException('offline'));
      expect(
        (await build(
          offline,
        ).load(_feed, episode, episode.transcripts[0]))!.segments.single.text,
        'fresh',
      );
    });

    test('never throws', () async {
      markDownloaded('g1');
      final episode = _episode();
      downloads.companions.clear();
      await build(_Server((_) => throw StateError('boom')))
          .saveForDownload(_feed, episode);
      expect(downloads.companions, isEmpty);
    });
  });

  group('B4 preserve or replace is decided with the write', () {
    test('a saved file the feed no longer lists is replaced by the '
        'preferred one on the next save', () async {
      markDownloaded('g1');
      final old = _episode();
      await build(_Server.standard()).saveForDownload(_feed, old);
      expect(
        (await build(_Server.standard()).savedTranscript(_feed, old))?.url,
        _vtt,
      );

      final changed = _episode(
        transcripts: [_ref(_srt, 'application/x-subrip')],
      );
      final server = _Server.standard();
      final service = build(server);
      await service.saveForDownload(_feed, changed);

      expect(server.requests.single.url, _srt);
      expect((await service.savedTranscript(_feed, changed))?.url, _srt);
      final offline = _Server((_) => throw http.ClientException('offline'));
      expect(
        (await build(
          offline,
        ).load(_feed, changed, changed.transcripts[0]))!.segments.single.text,
        'From SRT',
      );
    });

    test(
      'a saved file the feed still lists is kept, preferred or not',
      () async {
        markDownloaded('g1');
        final episode = _episode();
        await build(_Server.standard())
            .load(_feed, episode, episode.transcripts[1]);
        await settle();
        final server = _Server.standard();

        await build(server).saveForDownload(_feed, episode);

        expect(server.requests, isEmpty);
        expect(
          (await build(server).savedTranscript(_feed, episode))?.url,
          _srt,
        );
      },
    );

    test('a background save that was decided before another save wrote does '
        'not overwrite it', () async {
      markDownloaded('g1');
      final episode = _episode();
      final gate = Completer<bool>();
      final service = build(
        _Server.standard(),
        isDownloaded: (_, _) => gate.future,
      );
      // Streamed srt: nothing saved yet, so its background save is queued
      // behind the downloaded check.
      await service.load(_feed, episode, episode.transcripts[1]);
      // The download's own save writes the preferred transcript meanwhile.
      await service.saveForDownload(_feed, episode);
      expect((await service.savedTranscript(_feed, episode))?.url, _vtt);

      gate.complete(true);
      await settle();

      expect((await service.savedTranscript(_feed, episode))?.url, _vtt);
    });

    test('three concurrent saves of one episode write once', () async {
      markDownloaded('g1');
      final episode = _episode();
      final store = _OverlapStore(downloads);
      final service = build(_Server.standard(), store: store);

      await Future.wait([
        service.saveForDownload(_feed, episode),
        service.saveForDownload(_feed, episode),
        service.saveForDownload(_feed, episode),
      ]);

      expect(store.saves, 1);
    });
  });

  group('review fixes', () {
    test(
      'an oversized saved body is rejected without changing saved bytes',
      () async {
        markDownloaded('g1');
        final key = (normalizeFeedUrl(_feed), 'g1', CompanionKind.transcript);
        final header = utf8.encode('{"v":1,"url":"$_vtt","mime":"text/vtt"}\n');
        final cue = utf8.encode('${vttBody('oversized')}\n');
        final file = Uint8List(header.length + transcriptMaxBytes + 1)
          ..setAll(0, header)
          ..setAll(header.length, cue);
        downloads.companions[key] = file;
        final before = Uint8List.fromList(file);
        final server = _Server((_) => _Server.reply(503, const []));
        final episode = _episode();

        expect(
          await build(server).load(_feed, episode, episode.transcripts[0]),
          isNull,
        );
        expect(server.requests, hasLength(1));
        expect(saved('g1'), orderedEquals(before));
      },
    );

    test('a valid envelope with an unreadable body is repaired', () async {
      markDownloaded('g1');
      downloads.companions[(
        normalizeFeedUrl(_feed),
        'g1',
        CompanionKind.transcript,
      )] = Uint8List.fromList(
        utf8.encode('{"v":1,"url":"$_vtt","mime":"text/vtt"}\nWEBVTT\n'),
      );
      final episode = _episode();
      final ref = episode.transcripts[0];
      final online = build(_Server.standard(vtt: 'repaired'));
      final offline = build(_Server((_) => _Server.reply(503, const [])));

      expect(
        (await online.load(_feed, episode, ref))?.segments.single.text,
        'repaired',
      );
      await settle();
      expect(
        (await offline.load(_feed, episode, ref))?.segments.single.text,
        'repaired',
      );
    });

    test('a header that is not ours is damaged, not trusted', () async {
      markDownloaded('g1');
      final key = (normalizeFeedUrl(_feed), 'g1', CompanionKind.transcript);
      final episode = _episode();
      for (final header in [
        '{"v":2,"url":"$_vtt","mime":"text/vtt"}',
        '{"v":1,"url":"file:///etc/passwd","mime":"text/vtt"}',
        '{"v":1,"url":"$_vtt"}',
        '[1,2]',
        'x' * 5000,
      ]) {
        downloads.companions[key] = Uint8List.fromList(
          utf8.encode('$header\n${vttBody('stale')}'),
        );
        final server = _Server.standard(vtt: 'fresh');
        final result = await build(server)
            .load(_feed, episode, episode.transcripts[0]);
        expect(result!.segments.single.text, 'fresh', reason: header);
        expect(server.requests, hasLength(1), reason: header);
      }
    });

    test(
      'a different format at the same URL does not reuse a static parse',
      () async {
        final plain = _ref(_vtt, 'text/plain');
        final timed = _ref(_vtt, 'text/vtt');
        final episode = _episode(transcripts: [plain, timed]);
        final service = build(_Server.standard(vtt: 'Timed'));
        expect((await service.load(_feed, episode, plain))?.synced, isFalse);
        final result = await service.load(_feed, episode, timed);
        expect(result?.synced, isTrue);
        expect(result?.segments.single.text, 'Timed');
      },
    );

    test(
      'a saved file of another format at the same URL does not stand in',
      () async {
        markDownloaded('g1');
        final plain = _ref(_vtt, 'text/plain');
        final timed = _ref(_vtt, 'text/vtt');
        final episode = _episode(transcripts: [plain, timed]);
        await build(_Server.standard(vtt: 'Saved'))
            .saveForDownload(_feed, _episode(transcripts: [timed]));
        final server = _Server.standard(vtt: 'Other');
        final result = await build(server).load(_feed, episode, plain);
        expect(result?.synced, isFalse);
        expect(server.requests, hasLength(1));
      },
    );
  });

  /// A store that records what is saved and delegates to the fake manager.
  group('review 4', () {
    test(
      'a saved transcript is parsed once, however often it is opened',
      () async {
        markDownloaded('g1');
        final episode = _episode();
        await build(_Server.standard()).saveForDownload(_feed, episode);
        var parses = 0;
        final service = build(
          _Server((_) => throw http.ClientException('offline')),
          parse: (bytes, format) async {
            parses++;
            return parseTranscript(bytes, format);
          },
        );
        for (var i = 0; i < 3; i++) {
          final result = await service.load(
            _feed,
            episode,
            episode.transcripts[0],
          );
          expect(result!.segments.single.text, 'Hello');
        }
        expect(parses, 1);
      },
    );

    test(
      'after a fetch that was saved, reopening does not parse again',
      () async {
        markDownloaded('g1');
        final episode = _episode();
        var parses = 0;
        final service = build(
          _Server.standard(),
          parse: (bytes, format) async {
            parses++;
            return parseTranscript(bytes, format);
          },
        );
        await service.load(_feed, episode, episode.transcripts[0]);
        await settle();
        expect(saved('g1'), isNotNull);
        await service.load(_feed, episode, episode.transcripts[0]);
        expect(parses, 1);
      },
    );

    test(
      'every parse goes through the parse function (off the UI isolate)',
      () async {
        var parses = 0;
        final service = build(
          _Server.standard(),
          parse: (bytes, format) async {
            parses++;
            return parseTranscript(bytes, format);
          },
        );
        final episode = _episode();
        await service.load(_feed, episode, episode.transcripts[0]);
        expect(parses, 1);
      },
    );

    test(
      'a large transcript parses through the default isolate parser',
      () async {
        final lines = StringBuffer('WEBVTT\n\n');
        for (var i = 0; i < 4000; i++) {
          lines.write(
            '00:00:${(i % 60).toString().padLeft(2, '0')}.000 --> '
            '00:00:59.000\ncue number $i\n\n',
          );
        }
        final server = _Server(
          (_) => _Server.reply(200, utf8.encode('$lines')),
        );
        final episode = _episode();
        final result = await build(server)
            .load(_feed, episode, episode.transcripts[0]);
        expect(result!.segments, hasLength(4000));
      },
    );

    test('the start-up check is structural: no parse, no request', () async {
      markDownloaded('g1');
      downloads.companions[(
        normalizeFeedUrl(_feed),
        'g1',
        CompanionKind.transcript,
      )] = Uint8List.fromList(
        utf8.encode('{"v":1,"url":"$_vtt","mime":"text/vtt"}\nWEBVTT\n'),
      );
      var parses = 0;
      final server = _Server.standard();
      await build(
        server,
        parse: (bytes, format) async {
          parses++;
          return parseTranscript(bytes, format);
        },
      ).saveForDownload(_feed, _episode());
      expect(parses, 0);
      expect(server.requests, isEmpty);
    });

    test(
      'a streamed episode is never saved, and nothing waits for a save',
      () async {
        // Not downloaded: the manager is not asked to save anything.
        final store = _RecordingStore(downloads);
        final server = _Server.standard();
        final episode = _episode();
        final result = await build(
          server,
          store: store,
          isDownloaded: (_, _) async => false,
        ).load(_feed, episode, episode.transcripts[0]);
        await settle();
        expect(result!.segments.single.text, 'Hello');
        expect(store.saves, 0);

        // The answer never waits for the "is it downloaded" question.
        final never = Completer<bool>();
        final other = _Server.standard();
        final answered =
            await build(
                  other,
                  store: store,
                  isDownloaded: (_, _) => never.future,
                )
                .load(_feed, _episode(guid: 'g2'), _episode().transcripts[0])
                .timeout(const Duration(seconds: 5));
        expect(answered!.segments, hasLength(1));
        expect(store.saves, 0);
        never.complete(false);
        await settle();
        expect(store.saves, 0);
      },
    );

    test('a downloaded episode saves in the background', () async {
      markDownloaded('g1');
      final store = _RecordingStore(downloads);
      final episode = _episode();
      await build(
        _Server.standard(),
        store: store,
        isDownloaded: (_, _) async => true,
      ).load(_feed, episode, episode.transcripts[0]);
      await settle();
      expect(store.saves, 1);
      expect(saved('g1'), isNotNull);
    });

    test('savedTranscript tells which of the feed\'s files is saved', () async {
      markDownloaded('g1');
      final episode = _episode();
      final service = build(_Server.standard());
      expect(await service.savedTranscript(_feed, episode), isNull);
      await service.saveForDownload(_feed, episode);
      expect((await service.savedTranscript(_feed, episode))?.url, _vtt);
      // A saved file the feed no longer lists is not offered.
      final changed = _episode(
        transcripts: [_ref(_srt, 'application/x-subrip')],
      );
      expect(await service.savedTranscript(_feed, changed), isNull);
      // Damaged: none.
      downloads.companions[(
        normalizeFeedUrl(_feed),
        'g1',
        CompanionKind.transcript,
      )] = Uint8List.fromList([
        1,
        2,
        3,
      ]);
      expect(await service.savedTranscript(_feed, episode), isNull);
    });
  });
}

class _RecordingStore implements EpisodeCompanionStore {
  _RecordingStore(this._inner);

  final EpisodeCompanionStore _inner;
  var saves = 0;

  @override
  Future<Uint8List?> readCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
  ) => _inner.readCompanion(feedUrl, guid, kind);

  @override
  Future<bool> saveCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
    List<int> bytes,
  ) {
    saves++;
    return _inner.saveCompanion(feedUrl, guid, kind, bytes);
  }

  @override
  Future<void> deleteCompanion(Uri feedUrl, String guid, CompanionKind kind) =>
      _inner.deleteCompanion(feedUrl, guid, kind);
}

/// Counts saves; each takes a tick, so unserialized saves overlap.
class _OverlapStore implements EpisodeCompanionStore {
  _OverlapStore(this._inner);

  final EpisodeCompanionStore _inner;
  var saves = 0;

  @override
  Future<Uint8List?> readCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
  ) => _inner.readCompanion(feedUrl, guid, kind);

  @override
  Future<bool> saveCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
    List<int> bytes,
  ) async {
    saves++;
    await Future<void>.delayed(Duration.zero);
    return _inner.saveCompanion(feedUrl, guid, kind, bytes);
  }

  @override
  Future<void> deleteCompanion(Uri feedUrl, String guid, CompanionKind kind) =>
      _inner.deleteCompanion(feedUrl, guid, kind);
}
