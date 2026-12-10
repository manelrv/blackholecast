import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_page_finder.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final _ivooxFeed = Uri.parse(
  'https://feeds.ivoox.com/feed_fg_f1169241_filtro_1.xml',
);
final _ownFeed = Uri.parse('https://example.com/d/playlist/abc/podcast.rss');

String _fixture(String name) =>
    File('test/fixtures/pages/$name').readAsStringSync();

String _rss(String? date) =>
    '''<?xml version="1.0"?><rss version="2.0"><channel><title>Own Show</title>
${date == null ? '' : '<item><title>Newest</title><guid>n</guid><pubDate>$date</pubDate>'
              '<enclosure url="https://x.test/a.mp3" type="audio/mpeg" length="1"/></item>'}
</channel></rss>''';

/// Serves the iVoox page ([page], a fixture name, or a failure when null) and
/// the own feed; counts every request by host.
class _Web {
  _Web({
    this.page = 'ivoox_podcast_webfeed.html',
    this.ownDate = 'Fri, 04 Dec 2026 10:00:00 GMT',
    this.ownFails = false,
    this.pageFails = false,
  });

  final String page;
  final String? ownDate;
  final bool ownFails;
  final bool pageFails;
  var pageRequests = 0;
  var feedRequests = 0;

  late final client = MockClient((request) async {
    if (request.url.host == 'www.ivoox.com') {
      pageRequests++;
      if (pageFails) return http.Response('', 500);
      return http.Response(
        _fixture(page),
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    }
    feedRequests++;
    if (ownFails) return http.Response('', 500);
    return http.Response(_rss(ownDate), 200);
  });
}

Podcast _ivooxPodcast({
  Uri? feedUrl,
  String newest = '2022-02-11',
  bool dated = true,
}) => Podcast(
  feedUrl: feedUrl ?? _ivooxFeed,
  title: 'Escobula',
  episodes: [
    Episode(
      guid: 'old',
      title: 'Old episode',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/old.mp3')),
      publishedAt: dated ? DateTime.parse('${newest}T10:00:00Z') : null,
    ),
  ],
);

Future<void> _open(
  WidgetTester tester,
  _Web web,
  Podcast podcast, {
  FakePodcastRepository? repository,
  String locale = 'en',
}) async {
  final repo = repository ?? FakePodcastRepository([podcast]);
  await pumpApp(
    tester,
    repo,
    locale: locale,
    overrides: [
      feedPageFinderProvider.overrideWithValue(
        FeedPageFinder(client: web.client, userAgent: 'test'),
      ),
      feedFetcherProvider.overrideWithValue(
        FeedFetcher(client: web.client, userAgent: 'test'),
      ),
    ],
  );
  await tester.tap(find.byKey(ValueKey(podcast.feedUrl)));
  await tester.pumpAndSettle();
}

void main() {
  const stale = 'This iVoox feed stopped updating in 2022.';
  const own = 'The show has its own up-to-date feed.';

  group('shown (S2)', () {
    const texts = {
      'en': [
        'This iVoox feed stopped updating in 2022.',
        'The show has its own up-to-date feed.',
        'Follow the current feed',
      ],
      'es': [
        'Este feed de iVoox se dejó de actualizar en 2022.',
        'El programa tiene un feed propio al día.',
        'Seguir el feed actual',
      ],
      'ca': [
        "Aquest feed d'iVoox es va deixar d'actualitzar el 2022.",
        'El programa té un feed propi al dia.',
        'Segueix el feed actual',
      ],
    };
    texts.forEach((locale, expected) {
      testWidgets('an iVoox subscription whose page names a newer own feed '
          'says so, with the year and the button ($locale)', (tester) async {
        await _open(tester, _Web(), _ivooxPodcast(), locale: locale);
        for (final text in expected) {
          expect(find.text(text), findsOneWidget);
        }
      });
    });
  });

  group('no notice', () {
    testWidgets('when the own feed is not newer', (tester) async {
      await _open(
        tester,
        _Web(ownDate: 'Fri, 11 Feb 2022 10:00:00 GMT'),
        _ivooxPodcast(),
      );
      expect(find.text(stale), findsNothing);
    });

    testWidgets('when the own feed has no dated episode', (tester) async {
      await _open(tester, _Web(ownDate: null), _ivooxPodcast());
      expect(find.text(stale), findsNothing);
    });

    testWidgets('when the page names no feed', (tester) async {
      await _open(
        tester,
        _Web(page: 'ivoox_podcast_no_webfeed.html'),
        _ivooxPodcast(),
      );
      expect(find.text(stale), findsNothing);
    });

    testWidgets('when the page names an iVoox feed', (tester) async {
      final web = _Web(page: 'ivoox_podcast_ivoox_webfeed.html');
      await _open(tester, web, _ivooxPodcast());
      expect(find.text(stale), findsNothing);
      expect(web.feedRequests, 0);
    });

    testWidgets('for a podcast that is not from iVoox, with no request', (
      tester,
    ) async {
      final web = _Web();
      await _open(
        tester,
        web,
        _ivooxPodcast(feedUrl: Uri.parse('https://example.com/escobula.xml')),
      );
      expect(find.text(stale), findsNothing);
      expect(web.pageRequests + web.feedRequests, 0);
    });

    testWidgets('when the page cannot be read', (tester) async {
      await _open(tester, _Web(pageFails: true), _ivooxPodcast());
      expect(find.text(stale), findsNothing);
    });

    testWidgets('when the own feed cannot be read', (tester) async {
      await _open(tester, _Web(ownFails: true), _ivooxPodcast());
      expect(find.text(stale), findsNothing);
    });

    testWidgets('when the stored episodes have no date', (tester) async {
      await _open(tester, _Web(), _ivooxPodcast(dated: false));
      expect(find.text(stale), findsNothing);
    });
  });

  testWidgets('the check runs once per podcast per session', (tester) async {
    final web = _Web();
    final podcast = _ivooxPodcast();
    await _open(tester, web, podcast);
    expect(web.pageRequests, 1);
    expect(web.feedRequests, 1);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(podcast.feedUrl)));
    await tester.pumpAndSettle();

    expect(find.text(stale), findsOneWidget);
    expect(web.pageRequests, 1);
    expect(web.feedRequests, 1);
  });

  group('Follow the current feed', () {
    testWidgets('subscribes to the own feed and opens it; the old podcast '
        'stays until the user stops following it', (tester) async {
      final podcast = _ivooxPodcast();
      final repository = FakePodcastRepository([podcast])
        ..result = Podcast(
          feedUrl: _ownFeed,
          title: 'Own Show',
          episodes: [
            Episode(
              guid: 'n',
              title: 'Newest',
              enclosure: Enclosure(url: Uri.parse('https://x.test/a.mp3')),
              publishedAt: DateTime.utc(2026, 12, 4),
            ),
          ],
        );
      await _open(tester, _Web(), podcast, repository: repository);

      await tester.tap(find.text('Follow the current feed'));
      await tester.pumpAndSettle();

      expect(repository.subscribeCalls.map((c) => c.feedUrl), [_ownFeed]);
      expect(repository.unsubscribeCalls, isEmpty);
      expect(find.text('Own Show'), findsWidgets);
      expect(find.text(stale), findsNothing);

      // Back on the old podcast: still there, now offering to stop following.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(stale), findsOneWidget);
      expect(find.text(own), findsOneWidget);
      expect(find.text('Follow the current feed'), findsNothing);
      expect(find.text('Stop following this feed'), findsOneWidget);

      await tester.tap(find.text('Stop following this feed'));
      await tester.pumpAndSettle();
      expect(repository.unsubscribeCalls, isEmpty); // asks first
      await tester.tap(find.widgetWithText(TextButton, 'Unsubscribe'));
      await tester.pumpAndSettle();

      expect(repository.unsubscribeCalls, [_ivooxFeed]);
    });

    testWidgets('a user who already follows the own feed is only offered to '
        'stop following the iVoox one', (tester) async {
      final podcast = _ivooxPodcast();
      final repository = FakePodcastRepository([
        podcast,
        Podcast(feedUrl: _ownFeed, title: 'Own Show'),
      ]);
      await _open(tester, _Web(), podcast, repository: repository);

      expect(find.text(stale), findsOneWidget);
      expect(find.text('Follow the current feed'), findsNothing);
      expect(find.text('Stop following this feed'), findsOneWidget);
      expect(repository.subscribeCalls, isEmpty);
    });

    testWidgets('a failed subscribe says why and leaves the notice', (
      tester,
    ) async {
      final podcast = _ivooxPodcast();
      final repository = FakePodcastRepository([podcast])
        ..error = const FeedFetchException(FeedFetchErrorKind.timeout, 'x');
      await _open(tester, _Web(), podcast, repository: repository);

      await tester.tap(find.text('Follow the current feed'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('Follow the current feed'), findsOneWidget);
    });
  });
}
