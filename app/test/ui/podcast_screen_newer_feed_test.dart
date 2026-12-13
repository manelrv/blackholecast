import 'dart:io' show HttpDate;

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/pump_app.dart';

/// The abandoned feed notice on the podcast screen (S1-S3, S5 of
/// `odd/tasks/abandoned-feed-notice.md`).
final _oldFeed = Uri.parse('https://old.example.com/tambor.xml');
final _newFeed = Uri.parse('https://new.example.com/tambor.xml');

Episode _episode(String guid, String title, DateTime at) => Episode(
  guid: guid,
  title: title,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  publishedAt: at,
);

Podcast _old({DateTime? newest}) => Podcast(
  feedUrl: _oldFeed,
  title: 'Memorias de un tambor',
  author: 'Ana',
  episodes: [_episode('e1', 'Old episode', newest ?? DateTime.utc(2022, 5, 1))],
);

final _fresh = Podcast(
  feedUrl: _newFeed,
  title: 'Memorias de un tambor',
  author: 'Ana',
  episodes: [
    _episode('e1', 'Old episode', DateTime.utc(2022, 5, 1)),
    _episode('e2', 'Brand new episode', DateTime.now().toUtc()),
  ],
);

String _rss() {
  final date = HttpDate.format(DateTime.now().toUtc());
  return '''<?xml version="1.0"?><rss version="2.0"><channel><title>Memorias de un tambor</title>
<item><title>Brand new episode</title><guid>e2</guid><pubDate>$date</pubDate>
<enclosure url="https://cdn.example.com/e2.mp3" type="audio/mpeg" length="1"/></item>
</channel></rss>''';
}

Future<FakePodcastRepository> _open(
  WidgetTester tester, {
  Podcast? podcast,
  List<SearchResult>? results,
  FakeEpisodeStateRepository? states,
  String locale = 'en',
}) async {
  final shown = podcast ?? _old();
  final repo = FakePodcastRepository([shown])..result = _fresh;
  final client = MockClient(
    (request) async => request.url.host == _newFeed.host
        ? http.Response(_rss(), 200)
        : http.Response('', 500),
  );
  await pumpApp(
    tester,
    repo,
    locale: locale,
    episodeStates: states,
    overrides: [
      searchRepositoryProvider.overrideWithValue(
        FakeSearchRepository(
          results ??
              [
                SearchResult(
                  feedUrl: _newFeed,
                  title: 'Memorias de un tambor',
                  author: 'Ana',
                  source: SearchSource.server,
                ),
              ],
        ),
      ),
      feedFetcherProvider.overrideWithValue(
        FeedFetcher(client: client, userAgent: 'test'),
      ),
    ],
  );
  await tester.tap(find.byKey(ValueKey(shown.feedUrl)));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  group('shown (S1, S2, S5)', () {
    const texts = {
      'en': [
        'This feed has had no new episodes since 2022.',
        'The show publishes in another feed.',
        'Switch to the new feed',
      ],
      'es': [
        'Este feed no tiene episodios nuevos desde 2022.',
        'El programa publica en otro feed.',
        'Cambiar al feed nuevo',
      ],
      'ca': [
        'Aquest feed no té episodis nous des del 2022.',
        'El programa publica en un altre feed.',
        'Canvia al feed nou',
      ],
    };
    texts.forEach((locale, expected) {
      testWidgets('an abandoned feed with a newer feed of the same show says '
          'so, with the year and the button ($locale)', (tester) async {
        await _open(tester, locale: locale);
        for (final text in expected) {
          expect(find.text(text), findsOneWidget);
        }
      });
    });
  });

  group('no notice', () {
    testWidgets('when the feed published in the last 6 months', (tester) async {
      await _open(
        tester,
        podcast: _old(
          newest: DateTime.now().toUtc().subtract(const Duration(days: 30)),
        ),
      );
      expect(find.text('Switch to the new feed'), findsNothing);
    });

    testWidgets('when the directories have no other feed of the show', (
      tester,
    ) async {
      await _open(tester, results: const []);
      expect(find.text('Switch to the new feed'), findsNothing);
    });
  });

  testWidgets('switching follows the new feed, copies the progress and opens '
      'it; never switches by itself (S2-S4)', (tester) async {
    final playedAt = DateTime.utc(2022, 6, 1);
    final states = FakeEpisodeStateRepository({
      (_oldFeed, 'e1'): EpisodeState(played: true, playedAt: playedAt),
    });
    final repo = await _open(tester, states: states);
    expect(repo.subscribeCalls, isEmpty);

    await tester.tap(find.text('Switch to the new feed'));
    await tester.pumpAndSettle();

    expect(repo.subscribeCalls.map((c) => c.feedUrl), [_newFeed]);
    expect(states.restoreCalls, [
      (_newFeed, 'e1', EpisodeState(played: true, playedAt: playedAt)),
    ]);
    expect(find.text('Brand new episode'), findsOneWidget);
    expect(repo.unsubscribeCalls, isEmpty);
  });

  testWidgets('once switched, the old feed offers to stop following it, '
      'after asking', (tester) async {
    final repo = await _open(tester);
    await tester.tap(find.text('Switch to the new feed'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Switch to the new feed'), findsNothing);
    await tester.tap(find.text('Stop following this feed'));
    await tester.pumpAndSettle();
    expect(repo.unsubscribeCalls, isEmpty);
    await tester.tap(find.text('Unsubscribe').last);
    await tester.pumpAndSettle();
    expect(repo.unsubscribeCalls, [_oldFeed]);
  });

  testWidgets('a failed switch says so and changes nothing', (tester) async {
    final repo = await _open(tester);
    repo.error = const FeedFetchException(FeedFetchErrorKind.network, 'down');
    await tester.tap(find.text('Switch to the new feed'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not reach the server. Check your connection and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Switch to the new feed'), findsOneWidget);
  });
}
