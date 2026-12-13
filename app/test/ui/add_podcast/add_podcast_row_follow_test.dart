import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/pump_app.dart';

String _feed(String title, List<String> dates) {
  final items = [
    for (var i = 0; i < dates.length; i++)
      '<item><title>E$i</title><guid>$title-$i</guid><pubDate>${dates[i]}'
          '</pubDate><enclosure url="https://cdn.example.com/$title$i.mp3" '
          'type="audio/mpeg" length="1"/></item>',
  ];
  return '<rss version="2.0"><channel><title>$title</title>'
      '${items.join()}</channel></rss>';
}

final _old = _feed('Old', [
  'Mon, 06 Jun 2022 10:00:00 GMT',
  'Mon, 30 May 2022 10:00:00 GMT',
]);
final _current = _feed('Current', [
  'Sat, 12 Dec 2026 10:00:00 GMT',
  'Sat, 05 Dec 2026 10:00:00 GMT',
  'Sat, 28 Nov 2026 10:00:00 GMT',
]);

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final oldUrl = Uri.parse('https://old.example.com/feed.xml');
  final currentUrl = Uri.parse('https://current.example.com/feed.xml');

  /// Searches "show", taps the row's Follow; [bodies] maps a feed URL to its
  /// response (missing: fails). Returns the repository and the fetched URLs.
  Future<(FakePodcastRepository, List<Uri>)> follow(
    WidgetTester tester,
    SearchResult result,
    Map<Uri, String> bodies,
  ) async {
    final fetched = <Uri>[];
    final repo = FakePodcastRepository();
    await pumpApp(
      tester,
      repo,
      overrides: [
        searchRepositoryProvider.overrideWithValue(
          FakeSearchRepository([result]),
        ),
        feedFetcherProvider.overrideWithValue(_Fetcher(bodies, fetched)),
      ],
    );
    await openTab(tester, ShellTab.search);
    await tester.enterText(find.byKey(const ValueKey('search-field')), 'show');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(SearchResultRow),
        matching: find.text(l10n.searchFollow),
      ),
    );
    await tester.pumpAndSettle();
    return (repo, fetched);
  }

  SearchResult result(List<Uri> alternates) => SearchResult(
    feedUrl: oldUrl,
    title: 'Show',
    alternateFeedUrls: alternates,
    source: SearchSource.server,
  );

  testWidgets('Follow stores the alternate feed with the newest episode and '
      'fetches each candidate once', (tester) async {
    final (repo, fetched) = await follow(tester, result([currentUrl]), {
      oldUrl: _old,
      currentUrl: _current,
    });

    final call = repo.subscribeCalls.single;
    expect(call.feedUrl, currentUrl);
    expect(call.previewFeed!.podcast.episodes, hasLength(3));
    expect(fetched.toSet(), {oldUrl, currentUrl});
    expect(fetched, hasLength(2));
  });

  testWidgets('Follow on a single-candidate result follows its feed after '
      'one fetch', (tester) async {
    final (repo, fetched) = await follow(tester, result(const []), {
      oldUrl: _old,
    });

    final call = repo.subscribeCalls.single;
    expect(call.feedUrl, oldUrl);
    expect(call.previewFeed!.podcast.episodes, hasLength(2));
    expect(fetched, [oldUrl]);
  });

  testWidgets('Follow when every candidate fails shows the error and stores '
      'nothing', (tester) async {
    final (repo, fetched) = await follow(tester, result([currentUrl]), {});

    expect(find.text(l10n.feedErrorNetwork), findsOneWidget);
    expect(repo.subscribeCalls, isEmpty);
    expect(fetched.toSet(), {oldUrl, currentUrl});
  });
}

/// Serves [bodies] by URL and records every fetch; a URL without a body fails
/// like a real fetcher, without the timers of a real error response.
class _Fetcher extends FeedFetcher {
  _Fetcher(this.bodies, this.fetched)
    : super(
        client: MockClient(
          (request) async => http.Response(bodies[request.url]!, 200),
        ),
        userAgent: 'test',
      );

  final Map<Uri, String> bodies;
  final List<Uri> fetched;

  @override
  Future<FeedFetchResult> fetch(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedValidators? validators,
    int maxEpisodes = defaultEpisodeCap,
  }) {
    fetched.add(feedUrl);
    if (!bodies.containsKey(feedUrl)) {
      throw const FeedFetchException(FeedFetchErrorKind.network, 'x');
    }
    return super.fetch(feedUrl, credentials: credentials);
  }
}
