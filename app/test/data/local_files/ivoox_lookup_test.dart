import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_page_finder.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/local_files/ivoox_lookup.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_ivoox.dart';

/// S16 of `odd/tasks/i42-local-audio.md` (also S4, S15): the lookup of an
/// iVoox audio id on the page of the episode and the mirror feed of its
/// podcast, with nothing else asked and nothing stored.
const _agent = 'BlackholeCast/test';

IvooxLookup _lookup(http.Client client) => IvooxLookup(
  pages: FeedPageFinder(client: client, userAgent: _agent),
  feeds: FeedFetcher(
    client: client,
    userAgent: _agent,
    httpsHosts: IvooxLookup.feedHosts,
  ),
);

Future<IvooxLookupFailure> _failure(IvooxLookup lookup) async {
  try {
    await lookup.lookup(ivooxFixtureAudioId);
  } on IvooxLookupException catch (e) {
    return e.failure;
  }
  fail('the lookup should have failed');
}

void main() {
  group('lookup', () {
    test('reads the podcast from the page, then the item from its mirror feed '
        '(guid)', () async {
      final ivoox = FakeIvoox();
      final found = await _lookup(ivoox.client).lookup(ivooxFixtureAudioId);

      expect(found.match.title, 'Fixture episode title');
      expect(found.match.podcast, 'Fixture podcast');
      expect(
        found.match.cover,
        Uri.parse('https://img.example.com/episode.jpg'),
      );
      expect(found.feed, ivooxFixtureFeed);
      // The podcast page names no outside feed: the mirror is what to follow.
      expect(found.followFeed, ivooxFixtureFeed);
      // The related podcasts the page links are never read.
      expect(
        ivoox.urls.map((u) => u.toString()),
        containsAllInOrder([
          'https://www.ivoox.com/x_rf_${ivooxFixtureAudioId}_1.html',
          'https://www.ivoox.com/fixture-episode_rf_${ivooxFixtureAudioId}_1.html',
          ivooxFixtureFeed.toString(),
        ]),
      );
      expect(ivoox.urls.where((u) => u.path.contains('11178419')), isEmpty);
    });

    test('finds the item by the _mf_<id>_ of an iVoox enclosure too', () async {
      final ivoox = FakeIvoox()..feed = ivooxFeed(guid: 'tag:example,2026:abc');
      final found = await _lookup(ivoox.client).lookup(ivooxFixtureAudioId);
      expect(found.match.title, 'Fixture episode title');
    });

    test('asks only iVoox, with the id and nothing of the user', () async {
      final ivoox = FakeIvoox();
      await _lookup(ivoox.client).lookup(ivooxFixtureAudioId);
      expect(ivoox.requests, isNotEmpty);
      for (final request in ivoox.requests) {
        expect(request.method, 'GET');
        expect({
          'www.ivoox.com',
          'feeds.ivoox.com',
        }, contains(request.url.host));
        expect(request.url.scheme, 'https');
        expect(request.url.hasQuery, isFalse);
        expect(request.url.userInfo, isEmpty);
        expect(
          request.headers.keys.map((k) => k.toLowerCase()),
          isNot(anyOf(contains('cookie'), contains('authorization'))),
        );
        expect(request.headers['User-Agent'], _agent);
      }
      // Only the id (and iVoox's own slugs) are in the URLs, never a file name.
      final first = ivoox.requests.first.url;
      expect(
        first.toString(),
        'https://www.ivoox.com/x_rf_${ivooxFixtureAudioId}_1.html',
      );
    });

    test('a page that does not exist is not found', () async {
      final ivoox = FakeIvoox()..pageStatus = 404;
      expect(
        await _failure(_lookup(ivoox.client)),
        IvooxLookupFailure.notFound,
      );
      // No feed was asked, and nothing was asked twice.
      expect(ivoox.urls.where((u) => u.host == 'feeds.ivoox.com'), isEmpty);
      expect(ivoox.urls.toSet().length, ivoox.urls.length);
    });

    test('a page without the series it belongs to is not found', () async {
      final ivoox = FakeIvoox()..page = ivooxEpisodePage(partOfSeries: false);
      expect(
        await _failure(_lookup(ivoox.client)),
        IvooxLookupFailure.notFound,
      );
      expect(ivoox.urls.where((u) => u.host == 'feeds.ivoox.com'), isEmpty);
    });

    test('an item missing from the feed is not found', () async {
      final ivoox = FakeIvoox()..feed = ivooxFeed(withItem: false);
      expect(
        await _failure(_lookup(ivoox.client)),
        IvooxLookupFailure.notFound,
      );
    });

    test('a feed that does not exist is not found', () async {
      final ivoox = FakeIvoox()..feedStatus = 404;
      expect(
        await _failure(_lookup(ivoox.client)),
        IvooxLookupFailure.notFound,
      );
    });

    test('a network failure is a network error, asked once', () async {
      final ivoox = FakeIvoox()..failure = const SocketException('offline');
      expect(await _failure(_lookup(ivoox.client)), IvooxLookupFailure.network);
      expect(ivoox.requests, hasLength(1));
    });

    test('a server error is a network error', () async {
      final ivoox = FakeIvoox()..pageStatus = 503;
      expect(await _failure(_lookup(ivoox.client)), IvooxLookupFailure.network);
    });

    test('a feed that is not a feed is a parse error', () async {
      final ivoox = FakeIvoox()..feed = '<html>not a feed</html>';
      expect(await _failure(_lookup(ivoox.client)), IvooxLookupFailure.parse);
    });
  });

  group('completeFromLookup', () {
    late Directory scratch;
    late AppDatabase db;
    late DriftLocalFileLibrary library;
    final match = IvooxMatch(
      title: 'Fixture episode title',
      podcast: 'Fixture podcast',
      cover: Uri.parse('https://img.example.com/episode.jpg'),
    );

    setUp(() {
      scratch = Directory.systemTemp.createTempSync('ivoox_lookup_');
      db = AppDatabase(NativeDatabase.memory());
      library = DriftLocalFileLibrary(
        db,
        directory: () async => Directory('${scratch.path}/my_files'),
      );
    });
    tearDown(() async {
      await db.close();
      scratch.deleteSync(recursive: true);
    });

    Future<void> insert(
      String id, {
      bool titleFinal = false,
      String title = 'doctordoom-ivoox185319262',
      String? artist,
      String? album,
      String? cover,
    }) => db
        .into(db.localFiles)
        .insert(
          LocalFileRow(
            id: id,
            title: title,
            artist: artist,
            album: album,
            fileName: '$id.mp3',
            coverFileName: cover,
            originalName: 'doctordoom-ivoox185319262.mp3',
            sizeBytes: 10,
            mimeType: 'audio/mpeg',
            titleFinal: titleFinal,
            addedAt: DateTime.utc(2026, 12, 1),
          ),
        );

    test('fills title, artist, album and cover like the local match', () async {
      await insert('a');
      expect(await library.completeFromLookup('a', match), isTrue);
      final file = (await library.get('a'))!;
      expect(file.title, 'Fixture episode title');
      expect(file.artist, 'Fixture podcast');
      expect(file.album, 'Fixture podcast');
      expect(file.coverUrl, match.cover);
      expect(file.titleFinal, isTrue);
      // Done: a second lookup changes nothing.
      expect(await library.completeFromLookup('a', match), isFalse);
    });

    test('never replaces a tag, the user title or a stored cover', () async {
      await insert(
        'a',
        titleFinal: true,
        title: 'Tagged',
        artist: 'Tag artist',
        album: 'Tag album',
        cover: 'a.cover.jpg',
      );
      expect(await library.completeFromLookup('a', match), isFalse);
      final file = (await library.get('a'))!;
      expect(file.title, 'Tagged');
      expect(file.artist, 'Tag artist');
      expect(file.album, 'Tag album');
      expect(file.coverUrl, isNull);
      expect(file.coverPath, isNotNull);
    });

    test('writes nothing for a file that was deleted meanwhile', () async {
      expect(await library.completeFromLookup('gone', match), isFalse);
      expect(await db.select(db.localFiles).get(), isEmpty);
    });
  });
}
