import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/search/feed_choice.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String feed(String title, String? pubDate) =>
    '''<?xml version="1.0"?><rss version="2.0"><channel><title>$title</title>
<item><title>Ep</title><guid>g1</guid>${pubDate == null ? '' : '<pubDate>$pubDate</pubDate>'}
<enclosure url="https://x.test/a.mp3" type="audio/mpeg" length="1"/></item>
</channel></rss>''';

const oldDate = 'Mon, 06 Jun 2022 10:00:00 GMT';
const newDate = 'Wed, 07 Oct 2026 10:00:00 GMT';

SearchResult result(List<String> alternates) => SearchResult(
  feedUrl: Uri.parse('https://pi.test/f.xml'),
  title: 'Show',
  source: SearchSource.server,
  alternateFeedUrls: [for (final a in alternates) Uri.parse(a)],
);

FeedFetcher fetcher(
  Map<String, http.Response Function()> byUrl, [
  List<Uri>? seen,
]) => FeedFetcher(
  userAgent: 'test',
  client: MockClient((request) async {
    seen?.add(request.url);
    return (byUrl[request.url.toString()] ?? () => http.Response('', 500))();
  }),
);

void main() {
  test('the feed with the newest episode wins', () async {
    final seen = <Uri>[];
    final chosen = await chooseFeed(
      fetcher({
        'https://pi.test/f.xml': () => http.Response(feed('Old', oldDate), 200),
        'https://it.test/f.xml': () => http.Response(feed('New', newDate), 200),
      }, seen),
      result(['https://it.test/f.xml']),
    );
    expect(chosen.feedUrl.toString(), 'https://it.test/f.xml');
    expect(chosen.podcast.title, 'New');
    expect(seen, hasLength(2));
  });

  test('a tie goes to Podcast Index', () async {
    final chosen = await chooseFeed(
      fetcher({
        'https://pi.test/f.xml': () => http.Response(feed('PI', newDate), 200),
        'https://it.test/f.xml': () => http.Response(feed('IT', newDate), 200),
      }),
      result(['https://it.test/f.xml']),
    );
    expect(chosen.feedUrl.toString(), 'https://pi.test/f.xml');
  });

  test('a feed with dates beats one without', () async {
    final chosen = await chooseFeed(
      fetcher({
        'https://pi.test/f.xml': () => http.Response(feed('PI', null), 200),
        'https://it.test/f.xml': () => http.Response(feed('IT', oldDate), 200),
      }),
      result(['https://it.test/f.xml']),
    );
    expect(chosen.feedUrl.toString(), 'https://it.test/f.xml');
  });

  test('a failing candidate is skipped', () async {
    final chosen = await chooseFeed(
      fetcher({
        'https://it.test/f.xml': () => http.Response(feed('IT', oldDate), 200),
      }),
      result(['https://it.test/f.xml']),
    );
    expect(chosen.feedUrl.toString(), 'https://it.test/f.xml');
  });

  test('a single feed is fetched once; its failure surfaces', () async {
    final seen = <Uri>[];
    await expectLater(
      chooseFeed(fetcher({}, seen), result([])),
      throwsA(isA<FeedFetchException>()),
    );
    expect(seen, hasLength(1));
  });

  test('every candidate failing: the first error surfaces', () async {
    await expectLater(
      chooseFeed(
        fetcher({'https://pi.test/f.xml': () => http.Response('', 404)}),
        result(['https://it.test/f.xml']),
      ),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.notFound,
        ),
      ),
    );
  });

  group('resolve (iVoox mirrors, S6)', () {
    final ivoox = 'https://feeds.ivoox.com/feed_fg_f19_filtro_1.xml';
    Future<Uri> resolve(Uri u) async =>
        u.toString() == ivoox ? Uri.parse('https://omny.test/f.rss') : u;

    test('an iVoox candidate is fetched at its resolved feed', () async {
      final seen = <Uri>[];
      final chosen = await chooseFeed(
        fetcher({
          'https://omny.test/f.rss': () =>
              http.Response(feed('Omny', newDate), 200),
        }, seen),
        SearchResult(
          feedUrl: Uri.parse(ivoox),
          title: 'Show',
          source: SearchSource.server,
        ),
        resolve: resolve,
      );
      expect(chosen.feedUrl.toString(), 'https://omny.test/f.rss');
      expect(seen.map((u) => u.toString()), ['https://omny.test/f.rss']);
    });

    test('the resolved feed competes by newest episode', () async {
      final chosen = await chooseFeed(
        fetcher({
          'https://omny.test/f.rss': () =>
              http.Response(feed('Omny', oldDate), 200),
          'https://it.test/f.xml': () =>
              http.Response(feed('New', newDate), 200),
        }),
        SearchResult(
          feedUrl: Uri.parse(ivoox),
          title: 'Show',
          source: SearchSource.server,
          alternateFeedUrls: [Uri.parse('https://it.test/f.xml')],
        ),
        resolve: resolve,
      );
      expect(chosen.feedUrl.toString(), 'https://it.test/f.xml');
    });

    test('candidates resolving to the same feed are fetched once', () async {
      final seen = <Uri>[];
      await chooseFeed(
        fetcher({
          'https://omny.test/f.rss': () =>
              http.Response(feed('Omny', newDate), 200),
        }, seen),
        SearchResult(
          feedUrl: Uri.parse(ivoox),
          title: 'Show',
          source: SearchSource.server,
          alternateFeedUrls: [Uri.parse('https://omny.test/f.rss')],
        ),
        resolve: resolve,
      );
      expect(seen, hasLength(1));
    });
  });
}
