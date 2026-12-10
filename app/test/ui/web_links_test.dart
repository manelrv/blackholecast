import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// Serves [pages] by URL; records every requested URL.
class _Web {
  _Web(this.pages);
  final Map<String, String> pages;
  final requested = <String>[];

  late final client = MockClient((request) async {
    requested.add(request.url.toString());
    final body = pages[request.url.toString()];
    return http.Response(body ?? 'nope', body == null ? 404 : 200);
  });
}

Future<FakePodcastRepository> _open(
  WidgetTester tester,
  _Web web,
  String url,
) async {
  // The repository sees pages as "not a feed", like the real fetcher.
  final repo = FakePodcastRepository();
  repo.subscribeFailure = (u) =>
      u.host.endsWith('example.org') ||
          u.host.endsWith('ivoox.com') && u.host != 'feeds.ivoox.com'
      ? const FeedFetchException(FeedFetchErrorKind.notAFeed, 'not a feed')
      : null;
  await pumpApp(
    tester,
    repo,
    overrides: [httpClientProvider.overrideWithValue(web.client)],
  );
  await openTab(tester, ShellTab.search);
  await tester.enterText(find.byKey(const ValueKey('search-field')), url);
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, l10n.searchAddButton));
  // Not pumpAndSettle: the Add button spins while a choice sheet is open.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return repo;
}

void main() {
  testWidgets(
    'an iVoox podcast page without a webFeed subscribes to the iVoox feed',
    (tester) async {
      final web = _Web({
        'https://www.ivoox.com/podcast_sq_f11277629_1.html': '<html></html>',
      });
      final repo = await _open(
        tester,
        web,
        'https://www.ivoox.com/en/p_sq_f11277629_1.html',
      );
      expect(repo.subscribeCalls.map((c) => c.feedUrl.toString()), [
        'https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml',
      ]);
      // Once to resolve the link, once when the opened podcast screen checks
      // for a newer own feed (D44).
      expect(web.requested, [
        'https://www.ivoox.com/podcast_sq_f11277629_1.html',
        'https://www.ivoox.com/podcast_sq_f11277629_1.html',
      ]);
    },
  );

  testWidgets('an iVoox podcast page with a webFeed subscribes to it', (
    tester,
  ) async {
    final web = _Web({
      'https://www.ivoox.com/podcast_sq_f11277629_1.html':
          '<script type="application/ld+json">'
          '{"@type":"PodcastSeries","webFeed":"https://omny.test/f.rss"}'
          '</script>',
    });
    final repo = await _open(
      tester,
      web,
      'https://www.ivoox.com/en/p_sq_f11277629_1.html',
    );
    expect(repo.subscribeCalls.map((c) => c.feedUrl.toString()), [
      'https://omny.test/f.rss',
    ]);
  });

  testWidgets('a page with one feed link subscribes to that feed', (
    tester,
  ) async {
    final web = _Web({
      'https://blog.example.org/show':
          '<link rel="alternate" type="application/rss+xml" href="/feed.xml">',
    });
    final repo = await _open(tester, web, 'https://blog.example.org/show');
    expect(repo.subscribeCalls.map((c) => c.feedUrl.toString()), [
      'https://blog.example.org/show',
      'https://blog.example.org/feed.xml',
    ]);
    expect(find.text(l10n.feedErrorNoFeedOnPage), findsNothing);
  });

  testWidgets('several feeds ask which one', (tester) async {
    final web = _Web({
      'https://blog.example.org/show':
          '<link rel="alternate" type="application/rss+xml" href="/a.xml">'
          '<link rel="alternate" type="application/atom+xml" href="/b.xml">',
    });
    final repo = await _open(tester, web, 'https://blog.example.org/show');
    expect(find.text(l10n.feedChoiceTitle), findsOneWidget);
    expect(repo.subscribeCalls, hasLength(1)); // only the page itself so far
    await tester.tap(
      find.byKey(const ValueKey('feed-choice-https://blog.example.org/b.xml')),
    );
    await tester.pumpAndSettle();
    expect(
      repo.subscribeCalls.last.feedUrl.toString(),
      'https://blog.example.org/b.xml',
    );
  });

  testWidgets('a page with no feed says so', (tester) async {
    final web = _Web({'https://blog.example.org/show': '<html>hi</html>'});
    final repo = await _open(tester, web, 'https://blog.example.org/show');
    expect(find.text('No podcast feed found on that page'), findsOneWidget);
    expect(repo.subscribeCalls, hasLength(1));
  });

  testWidgets('an unreachable page shows the network error', (tester) async {
    final web = _Web({});
    await _open(tester, web, 'https://blog.example.org/missing');
    expect(find.text(l10n.feedErrorNotFound), findsOneWidget);
  });

  testWidgets('a real feed URL is subscribed directly, no page request', (
    tester,
  ) async {
    final web = _Web({});
    final repo = await _open(tester, web, 'https://feeds.example.com/x.xml');
    expect(repo.subscribeCalls.map((c) => c.feedUrl.toString()), [
      'https://feeds.example.com/x.xml',
    ]);
    expect(web.requested, isEmpty);
  });

  testWidgets('texts exist in es and ca', (tester) async {
    for (final code in ['es', 'ca']) {
      final t = lookupAppLocalizations(Locale(code));
      expect(t.feedErrorNoFeedOnPage, isNot(l10n.feedErrorNoFeedOnPage));
      expect(t.feedChoiceTitle, isNot(l10n.feedChoiceTitle));
    }
  });
}
