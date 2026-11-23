import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/chapters_service.dart';
import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/id3_builder.dart';

final _feed = Uri.parse('https://feed.example.com/rss');
final _json = Uri.parse('https://feed.example.com/chapters/g1.json');
final _audio = Uri.parse('https://cdn.example.net/g1.mp3');

const _jsonBody =
    '{"version":"1.2.0","chapters":['
    '{"startTime":0,"title":"Intro"},{"startTime":90,"title":"Main"}]}';

Episode _episode({String guid = 'g1', Uri? chapters, Uri? enclosure}) =>
    Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(url: enclosure ?? _audio),
      chapters: chapters == null
          ? null
          : ChaptersRef(url: chapters, mimeType: 'application/json+chapters'),
    );

Uint8List _id3Tag() => id3Tag([
  chapFrame('c1', 0, 60000, title: 'ID3 one'),
  chapFrame('c2', 60000, 120000, title: 'ID3 two'),
]);

/// Fake server: records every request.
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

  /// JSON at the chapters URL, an ID3 header answer (206) at the audio URL.
  static _Server standard({List<int>? audioHead, String json = _jsonBody}) =>
      _Server((request) {
        if (request.url.path.endsWith('.json')) {
          return reply(200, utf8.encode(json));
        }
        final head = audioHead ?? _id3Tag();
        return reply(
          206,
          head,
          headers: {'content-range': 'bytes 0-${head.length - 1}/9999999'},
        );
      });
}

void main() {
  late Directory dir;
  late FakeDownloadManager downloads;
  late FakeLocalEpisodeFiles files;
  late FakeCredentialStore credentials;

  ChaptersService build(_Server server, {int cacheSize = 16}) =>
      ChaptersService(
        http: CompanionHttp(
          client: server.client,
          userAgent: 'BlackholeCast/t',
        ),
        store: downloads,
        localFiles: files,
        credentials: credentials,
        cacheSize: cacheSize,
      );

  EpisodeDownload downloaded(String guid) => EpisodeDownload(
    feedUrl: _feed,
    guid: guid,
    status: DownloadStatus.downloaded,
    createdAt: DateTime.utc(2026, 1, 1),
    attemptId: 'a',
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chapters_service_test');
    downloads = FakeDownloadManager();
    files = FakeLocalEpisodeFiles();
    credentials = FakeCredentialStore();
  });
  tearDown(() => dir.delete(recursive: true));

  group('podcast:chapters JSON', () {
    test('is fetched with the app User-Agent and parsed', () async {
      final server = _Server.standard();
      final chapters = await build(server)
          .load(_feed, _episode(chapters: _json));
      expect(chapters.map((c) => c.title), ['Intro', 'Main']);
      expect(server.requests, hasLength(1));
      expect(server.requests.single.url, _json);
      expect(server.requests.single.headers['User-Agent'], 'BlackholeCast/t');
      expect(server.requests.single.headers.containsKey('Range'), isFalse);
    });

    test('the feed login goes only to the feed origin', () async {
      credentials.seed(
        _feed,
        const FeedCredentials(username: 'u', password: 'p'),
      );
      final same = _Server.standard();
      await build(same).load(_feed, _episode(chapters: _json));
      expect(
        same.requests.single.headers['Authorization'],
        'Basic ${base64.encode(utf8.encode('u:p'))}',
      );

      final other = _Server.standard();
      await build(other).load(
        _feed,
        _episode(chapters: Uri.parse('https://chapters.example.org/g1.json')),
      );
      expect(
        other.requests.first.headers.containsKey('Authorization'),
        isFalse,
      );

      final scheme = _Server.standard();
      await build(scheme).load(
        _feed,
        _episode(chapters: Uri.parse('http://feed.example.com/g1.json')),
      );
      expect(
        scheme.requests.first.headers.containsKey('Authorization'),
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
            headers: {'location': 'https://cdn.example.org/c.json'},
          );
        }
        return _Server.reply(200, utf8.encode(_jsonBody));
      });
      final chapters = await build(server)
          .load(_feed, _episode(chapters: _json));
      expect(chapters, hasLength(2));
      expect(server.requests[0].headers['Authorization'], isNotNull);
      expect(server.requests[1].headers.containsKey('Authorization'), isFalse);
    });

    test('an unreadable keychain still fetches, without a login', () async {
      credentials
        ..seed(_feed, const FeedCredentials(username: 'u', password: 'p'))
        ..failReads = true;
      final server = _Server.standard();
      final chapters = await build(server)
          .load(_feed, _episode(chapters: _json));
      expect(chapters, hasLength(2));
      expect(
        server.requests.single.headers.containsKey('Authorization'),
        isFalse,
      );
    });

    test(
      'when it gives nothing the ID3 header of the audio is tried',
      () async {
        for (final json in ['not json', '{"chapters":[]}']) {
          final server = _Server.standard(json: json);
          final chapters = await build(server)
              .load(_feed, _episode(chapters: _json));
          expect(chapters.map((c) => c.title), [
            'ID3 one',
            'ID3 two',
          ], reason: json);
          expect(server.requests, hasLength(2));
        }
      },
    );

    test('when it has chapters the audio is not touched', () async {
      final server = _Server.standard();
      await build(server).load(_feed, _episode(chapters: _json));
      expect(server.requests.every((r) => r.url == _json), isTrue);
    });
  });

  group('ID3 from the streamed header', () {
    test('asks for bytes 0-1048575 once, with no login', () async {
      credentials.seed(
        _feed,
        const FeedCredentials(username: 'u', password: 'p'),
      );
      final server = _Server.standard();
      // The audio is on the feed's origin: still no login (the player
      // streams without one too).
      final chapters = await build(server).load(
        _feed,
        _episode(enclosure: Uri.parse('https://feed.example.com/g1.mp3')),
      );
      expect(chapters.map((c) => c.title), ['ID3 one', 'ID3 two']);
      final request = server.requests.single;
      expect(request.headers['Range'], 'bytes=0-1048575');
      expect(request.headers['User-Agent'], 'BlackholeCast/t');
      expect(request.headers.containsKey('Authorization'), isFalse);
    });

    test('a server that ignores Range (200) gives up quietly', () async {
      final server = _Server((_) => _Server.reply(200, _id3Tag()));
      expect(await build(server).load(_feed, _episode()), isEmpty);
    });

    test('only a 206 that starts at byte 0 is read', () async {
      for (final range in [
        'bytes 100-999/5000',
        'bytes */5000',
        'nonsense',
        null,
      ]) {
        final server = _Server(
          (_) =>
              _Server.reply(206, _id3Tag(), headers: {'content-range': ?range}),
        );
        expect(
          await build(server).load(_feed, _episode()),
          isEmpty,
          reason: '$range',
        );
      }
    });

    test('a tag that does not fit in the header gives up quietly', () async {
      final head = id3Tag(
        const [],
        declaredSize: 3 * 1024 * 1024,
        body: List.filled(500, 0),
      );
      final server = _Server(
        (_) => _Server.reply(
          206,
          head,
          headers: {'content-range': 'bytes 0-509/9999999'},
        ),
      );
      expect(await build(server).load(_feed, _episode()), isEmpty);
    });

    test('a body over 1 MiB is not read', () async {
      final server = _Server(
        (_) => _Server.reply(
          206,
          Uint8List(1024 * 1024 + 1),
          headers: {'content-range': 'bytes 0-1048576/9999999'},
        ),
      );
      expect(await build(server).load(_feed, _episode()), isEmpty);
    });

    test('audio without ID3 gives no chapters', () async {
      final server = _Server(
        (_) => _Server.reply(
          206,
          List.filled(2000, 0xff),
          headers: {'content-range': 'bytes 0-1999/9999999'},
        ),
      );
      expect(await build(server).load(_feed, _episode()), isEmpty);
    });

    test('an enclosure that is not http(s) is not requested', () async {
      final server = _Server.standard();
      final chapters = await build(server).load(
        _feed,
        _episode(enclosure: Uri.parse('ftp://cdn.example.net/g1.mp3')),
      );
      expect(chapters, isEmpty);
      expect(server.requests, isEmpty);
    });
  });

  group('ID3 from the downloaded file', () {
    test('is read from disk, no request', () async {
      final file = File('${dir.path}/g1.mp3')
        ..writeAsBytesSync([..._id3Tag(), 0xff, 0xfb, 0, 0]);
      files = FakeLocalEpisodeFiles({(_feed, 'g1'): file.path});
      final server = _Server.standard();
      final chapters = await build(server).load(_feed, _episode());
      expect(chapters.map((c) => c.title), ['ID3 one', 'ID3 two']);
      expect(server.requests, isEmpty);
    });

    test('a tag bigger than the file or than 16 MiB gives none', () async {
      final lying = File('${dir.path}/lying.mp3')
        ..writeAsBytesSync(id3Tag(const [], declaredSize: 5000, padding: 100));
      files = FakeLocalEpisodeFiles({(_feed, 'g1'): lying.path});
      expect(await build(_Server.standard()).load(_feed, _episode()), isEmpty);

      final huge = File('${dir.path}/huge.mp3')
        ..writeAsBytesSync(
          id3Tag(const [], declaredSize: 20 * 1024 * 1024, padding: 100),
        );
      files = FakeLocalEpisodeFiles({(_feed, 'g1'): huge.path});
      expect(await build(_Server.standard()).load(_feed, _episode()), isEmpty);
    });

    test('a missing or unreadable file gives none and never throws', () async {
      files = FakeLocalEpisodeFiles({(_feed, 'g1'): '${dir.path}/gone.mp3'});
      final server = _Server.standard();
      expect(await build(server).load(_feed, _episode()), isEmpty);
      expect(server.requests, isEmpty, reason: 'the file is the source');
    });

    test('a failing file lookup falls back to the stream', () async {
      files = FakeLocalEpisodeFiles()..error = StateError('no');
      final server = _Server.standard();
      final chapters = await build(server).load(_feed, _episode());
      expect(chapters, hasLength(2));
      expect(server.requests.single.headers['Range'], 'bytes=0-1048575');
    });
  });

  group('offline (saved with the download)', () {
    test('a saved JSON file is used without the network', () async {
      downloads.seed(downloaded('g1'));
      await downloads.saveCompanion(
        _feed,
        'g1',
        CompanionKind.chapters,
        utf8.encode(_jsonBody),
      );
      final server = _Server((_) => throw http.ClientException('offline'));
      final chapters = await build(server)
          .load(_feed, _episode(chapters: _json));
      expect(chapters.map((c) => c.title), ['Intro', 'Main']);
      expect(server.requests, isEmpty);
    });

    test('a saved file that is garbage falls back to the sources', () async {
      downloads.seed(downloaded('g1'));
      await downloads.saveCompanion(_feed, 'g1', CompanionKind.chapters, [
        1,
        2,
        3,
      ]);
      final server = _Server.standard();
      final chapters = await build(server)
          .load(_feed, _episode(chapters: _json));
      expect(chapters, hasLength(2));
    });

    test(
      'a downloaded episode gets the JSON saved when it is loaded',
      () async {
        downloads.seed(downloaded('g1'));
        await build(_Server.standard()).load(_feed, _episode(chapters: _json));
        expect(
          utf8.decode(
            (await downloads.readCompanion(
              _feed,
              'g1',
              CompanionKind.chapters,
            ))!,
          ),
          _jsonBody,
        );
      },
    );

    test('a streamed episode saves nothing', () async {
      await build(_Server.standard()).load(_feed, _episode(chapters: _json));
      expect(downloads.companions, isEmpty);
    });

    group('saveForDownload', () {
      test('fetches and saves the JSON of a downloaded episode', () async {
        downloads.seed(downloaded('g1'));
        final server = _Server.standard();
        await build(server).saveForDownload(_feed, _episode(chapters: _json));
        expect(
          utf8.decode(
            (await downloads.readCompanion(
              _feed,
              'g1',
              CompanionKind.chapters,
            ))!,
          ),
          _jsonBody,
        );
        expect(server.requests.single.url, _json);
      });

      test(
        'does nothing without podcast:chapters or when already saved',
        () async {
          downloads.seed(downloaded('g1'));
          final server = _Server.standard();
          final service = build(server);
          await service.saveForDownload(_feed, _episode());
          expect(server.requests, isEmpty);
          await service.saveForDownload(_feed, _episode(chapters: _json));
          await service.saveForDownload(_feed, _episode(chapters: _json));
          expect(server.requests, hasLength(1));
        },
      );

      test('saves only what parses to chapters', () async {
        downloads.seed(downloaded('g1'));
        for (final body in ['junk', '{"chapters":[]}']) {
          await build(_Server.standard(json: body))
              .saveForDownload(_feed, _episode(chapters: _json));
        }
        expect(downloads.companions, isEmpty);
      });

      test('an episode that is not downloaded keeps nothing', () async {
        await build(_Server.standard())
            .saveForDownload(_feed, _episode(chapters: _json));
        expect(downloads.companions, isEmpty);
      });

      test('never throws', () async {
        downloads.seed(downloaded('g1'));
        final server = _Server((_) => throw StateError('boom'));
        await build(server).saveForDownload(_feed, _episode(chapters: _json));
      });
    });
  });

  test('downloaded JSON supersedes a cached streaming ID3 fallback', () async {
    final episode = _episode(chapters: _json);
    var jsonUp = false;
    final audio = _id3Tag();
    final server = _Server((request) {
      if (request.url == _json) {
        return jsonUp
            ? _Server.reply(200, utf8.encode(_jsonBody))
            : _Server.reply(503, []);
      }
      return _Server.reply(
        206,
        audio,
        headers: {'content-range': 'bytes 0-${audio.length - 1}/1000'},
      );
    });
    final service = build(server);
    expect((await service.load(_feed, episode)).first.title, 'ID3 one');
    downloads.seed(downloaded(episode.guid));
    jsonUp = true;
    await service.saveForDownload(_feed, episode);
    expect(
      await downloads.readCompanion(
        _feed,
        episode.guid,
        CompanionKind.chapters,
      ),
      isNotNull,
    );
    jsonUp = false;
    final before = server.requests.length;
    expect((await service.load(_feed, episode)).first.title, 'Intro');
    expect(server.requests, hasLength(before));
  });

  test('a companion saved by someone else beats a cached fallback', () async {
    final episode = _episode(chapters: _json);
    final audio = _id3Tag();
    final server = _Server(
      (request) => request.url == _json
          ? _Server.reply(503, [])
          : _Server.reply(
              206,
              audio,
              headers: {'content-range': 'bytes 0-${audio.length - 1}/1000'},
            ),
    );
    final service = build(server);
    expect((await service.load(_feed, episode)).first.title, 'ID3 one');
    downloads.seed(downloaded(episode.guid));
    await downloads.saveCompanion(
      _feed,
      episode.guid,
      CompanionKind.chapters,
      utf8.encode(_jsonBody),
    );
    final before = server.requests.length;
    expect((await service.load(_feed, episode)).first.title, 'Intro');
    expect(server.requests, hasLength(before));
  });

  test('saving a download invalidates older in-memory JSON', () async {
    final episode = _episode(chapters: _json);
    var body = _jsonBody;
    final server = _Server((_) => _Server.reply(200, utf8.encode(body)));
    final service = build(server);
    expect(await service.load(_feed, episode), hasLength(2));
    body = '{"chapters":[{"startTime":0,"title":"Updated"}]}';
    downloads.seed(downloaded(episode.guid));
    await service.saveForDownload(_feed, episode);
    body = '{"chapters":[]}';
    final before = server.requests.length;
    expect((await service.load(_feed, episode)).single.title, 'Updated');
    expect(server.requests, hasLength(before));
  });

  group('cache', () {
    test('chapters are kept in memory for the next load', () async {
      final server = _Server.standard();
      final service = build(server);
      final first = await service.load(_feed, _episode(chapters: _json));
      final second = await service.load(
        Uri.parse('HTTPS://Feed.example.com:443/rss'),
        _episode(chapters: _json),
      );
      expect(second, first);
      expect(server.requests, hasLength(1));
    });

    test('an empty answer is not remembered', () async {
      var up = false;
      final server = _Server(
        (_) => up
            ? _Server.reply(200, utf8.encode(_jsonBody))
            : _Server.reply(500, const []),
      );
      final service = build(server);
      expect(await service.load(_feed, _episode(chapters: _json)), isEmpty);
      up = true;
      expect(
        await service.load(_feed, _episode(chapters: _json)),
        hasLength(2),
      );
    });

    test('loads of the same episode in flight share one fetch', () async {
      final gate = Completer<void>();
      final server = _Server((request) async {
        await gate.future;
        return _Server.reply(200, utf8.encode(_jsonBody));
      });
      final service = build(server);
      final a = service.load(_feed, _episode(chapters: _json));
      final b = service.load(_feed, _episode(chapters: _json));
      gate.complete();
      expect(await a, hasLength(2));
      expect(await b, hasLength(2));
      expect(server.requests, hasLength(1));
    });

    test('keeps only the most recent episodes', () async {
      final server = _Server.standard();
      final service = build(server, cacheSize: 2);
      for (final g in ['a', 'b', 'c']) {
        await service.load(_feed, _episode(guid: g, chapters: _json));
      }
      expect(server.requests, hasLength(3));
      await service.load(_feed, _episode(guid: 'c', chapters: _json));
      expect(server.requests, hasLength(3));
      await service.load(_feed, _episode(guid: 'a', chapters: _json));
      expect(server.requests, hasLength(4));
    });
  });

  test('no chapters anywhere is an empty list, and nothing throws', () async {
    final failing = _Server((_) => throw http.ClientException('down'));
    expect(
      await build(failing).load(_feed, _episode(chapters: _json)),
      isEmpty,
    );
    final notFound = _Server((_) => _Server.reply(404, const []));
    expect(await build(notFound).load(_feed, _episode()), isEmpty);
  });
}
