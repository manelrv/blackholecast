import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_parser.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/episode_filter_bar.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/big_feed.dart';
import '../support/fake_search_repository.dart';
import '../support/pump_app.dart';

// Keep streamed parsing in the widget test's zone, not in an isolate.
class _InPlaceFeedParser extends FeedParser {
  const _InPlaceFeedParser();
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final result = resultOf('Directory title');
  final follow = find.widgetWithText(FilledButton, l10n.searchFollow);
  late AppDatabase db;
  late DriftPodcastRepository repository;
  late FeedFetcher fetcher;
  late List<http.Request> requests;
  late FutureOr<http.Response> Function(http.Request) respond;

  setUp(() {
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    addTearDown(db.close);
    requests = [];
    respond = (_) => http.Response(feedOf(1), 200);
    fetcher = FeedFetcher(
      client: MockClient((request) async {
        requests.add(request);
        return respond(request);
      }),
      userAgent: 'test',
      parser: const _InPlaceFeedParser(),
      maxBytes: 100 * 1024,
    );
    repository = DriftPodcastRepository(db, fetcher);
  });

  Future<void> openPreview(WidgetTester tester, {String? feedUrl}) async {
    await pumpApp(
      tester,
      repository,
      overrides: [feedFetcherProvider.overrideWithValue(fetcher)],
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => PodcastPreviewScreen(
            result: feedUrl == null
                ? result
                : resultOf('Directory title', feedUrl: feedUrl),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  List<Podcast> subscriptions(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(PodcastPreviewScreen)),
  ).read(subscriptionsProvider).requireValue;

  testWidgets('the stored podcast applies and remembers each episode order', (
    tester,
  ) async {
    respond = (_) => http.Response('''
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel><title>Sort show</title>
    <item><title>Newest</title><guid>new</guid>
      <enclosure url="https://cdn.example.com/new.mp3" type="audio/mpeg"/>
      <pubDate>03 Jan 2026 00:00:00 +0000</pubDate>
      <itunes:duration>30</itunes:duration>
    </item>
    <item><title>Middle</title><guid>middle</guid>
      <enclosure url="https://cdn.example.com/middle.mp3" type="audio/mpeg"/>
      <pubDate>02 Jan 2026 00:00:00 +0000</pubDate>
      <itunes:duration>10</itunes:duration>
    </item>
    <item><title>Oldest</title><guid>old</guid>
      <enclosure url="https://cdn.example.com/old.mp3" type="audio/mpeg"/>
      <pubDate>01 Jan 2026 00:00:00 +0000</pubDate>
      <itunes:duration>20</itunes:duration>
    </item>
  </channel>
</rss>''', 200);
    final feed = Uri.parse('https://example.com/sort-show.xml');
    await repository.subscribe(feed);

    Future<void> openStoredPodcast() async {
      await pumpApp(
        tester,
        repository,
        episodeStates: DriftEpisodeStateRepository(db),
        podcastPlayback: DriftPodcastPlaybackSettingsRepository(db),
        overrides: [
          screenPreferencesRepositoryProvider.overrideWithValue(
            InMemoryScreenPreferences(),
          ),
        ],
      );
      await tester.tap(find.byKey(ValueKey(feed)));
      await tester.pumpAndSettle();
    }

    void expectOrder(String label, List<String> titles) {
      final rows = tester.widgetList<ListTile>(find.byType(ListTile));
      expect(
        [
          find.text(l10n.sortButton(label)).evaluate().length,
          rows.map((row) => (row.title! as Text).data!).toList(),
        ],
        [1, titles],
        reason: 'Sort label and rows for $label',
      );
    }

    Future<void> select(String option) async {
      await tester.tap(find.byKey(const ValueKey('episode-sort')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<EpisodeSortChoice>, option),
      );
      await tester.pumpAndSettle();
    }

    try {
      await openStoredPodcast();
      await tester.tap(find.byKey(const ValueKey('tab-unplayed')));
      await tester.pumpAndSettle();
      expectOrder(l10n.sortNewestFirst, ['Newest', 'Middle', 'Oldest']);

      await select(l10n.sortOldestFirst);
      expectOrder(l10n.sortOldestFirst, ['Oldest', 'Middle', 'Newest']);
      await select(l10n.smartListSortLongest);
      expectOrder(l10n.smartListSortLongest, ['Newest', 'Oldest', 'Middle']);

      // Reopen with fresh providers so this reads the saved order from Drift.
      await tester.pumpWidget(const SizedBox.shrink());
      await openStoredPodcast();
      expectOrder(l10n.smartListSortLongest, ['Newest', 'Oldest', 'Middle']);

      await select(l10n.sortNewestFirst);
      expectOrder(l10n.sortNewestFirst, ['Newest', 'Middle', 'Oldest']);
      await select(l10n.smartListSortShortest);
      expectOrder(l10n.smartListSortShortest, ['Middle', 'Oldest', 'Newest']);
      await select(l10n.sortDefaultOption(l10n.sortNewestFirst));
      expectOrder(l10n.sortNewestFirst, ['Newest', 'Middle', 'Oldest']);
    } finally {
      // Cancel the app's live Drift streams before the database teardown.
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a loaded preview follows without another feed request', (
    tester,
  ) async {
    respond = (_) {
      if (requests.length != 1) return http.Response('', 503);
      return http.Response(feedOf(1), 200, headers: {'etag': '"preview"'});
    };
    await openPreview(tester);
    await tester.pumpAndSettle();
    expect(find.text('Ep 0'), findsOneWidget);
    expect(requests, hasLength(1));

    await tester.tap(follow);
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.url), [result.feedUrl]);
    final stored = subscriptions(tester).single;
    expect(stored.title, 'Big show');
    expect(stored.episodes.map((episode) => episode.guid), ['g0']);
    expect(follow, findsNothing);

    respond = (_) => http.Response('', 304);
    final fresh = await tester.runAsync(
      () => repository.refresh(result.feedUrl),
    );
    expect(fresh, isEmpty);
    expect(requests.last.headers['If-None-Match'], '"preview"');
  });

  for (final loading in [true, false]) {
    final state = loading ? 'loading' : 'failed';
    testWidgets('following a $state preview fetches the feed once more', (
      tester,
    ) async {
      final preview = Completer<http.Response>();
      if (!loading) preview.complete(http.Response('', 503));
      respond = (_) {
        if (requests.length == 1) return preview.future;
        return http.Response(feedOf(1), 200);
      };
      await openPreview(tester);
      expect(requests, hasLength(1));
      expect(find.text('Ep 0'), findsNothing);

      await tester.tap(follow);
      await tester.pumpAndSettle();

      expect(requests.map((request) => request.url), [
        result.feedUrl,
        result.feedUrl,
      ]);
      final stored = subscriptions(tester).single;
      expect(stored.episodes.map((episode) => episode.guid), ['g0']);
      expect(find.text('Ep 0'), findsOneWidget);
      expect(follow, findsNothing);
      if (loading) {
        preview.complete(http.Response(feedOf(1), 200));
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('following again fetches with the previously raised cap (D43)', (
    tester,
  ) async {
    final body = feedOf(2100);
    respond = (_) => http.Response(body, 200);
    await tester.runAsync(() async {
      await repository.subscribe(result.feedUrl);
      await repository.loadMoreEpisodes(result.feedUrl);
      await repository.unsubscribe(result.feedUrl);
    });
    requests.clear();
    await openPreview(tester);
    await tester.pumpAndSettle();
    expect(subscriptions(tester), isEmpty);
    expect(requests, hasLength(1));

    final stored = await tester.runAsync(() async {
      await tester.tap(follow);
      final podcasts = await repository
          .watchSubscriptions()
          .firstWhere((podcasts) => podcasts.isNotEmpty)
          .timeout(const Duration(seconds: 5));
      return podcasts.single;
    });
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.url), [
      result.feedUrl,
      result.feedUrl,
    ]);
    expect(stored!.episodeCap, 2000);
    expect(stored.totalEpisodes, 2100);
    expect(stored.episodes, hasLength(2000));
    expect(stored.episodes.map((episode) => episode.guid), contains('g100'));
    expect(follow, findsNothing);
  });

  testWidgets('following a preview with URL credentials fetches again', (
    tester,
  ) async {
    final url = result.feedUrl.replace(userInfo: 'user:password');
    await openPreview(tester, feedUrl: url.toString());
    await tester.pumpAndSettle();
    expect(find.text('Ep 0'), findsOneWidget);

    await tester.tap(follow);
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.url), [
      result.feedUrl,
      result.feedUrl,
    ]);
    expect(requests.map((request) => request.headers['Authorization']), [
      'Basic dXNlcjpwYXNzd29yZA==',
      'Basic dXNlcjpwYXNzd29yZA==',
    ]);
    final stored = subscriptions(tester).single;
    expect(stored.feedUrl, result.feedUrl);
    expect(stored.episodes.map((episode) => episode.guid), ['g0']);
    expect(follow, findsNothing);
  });
}
