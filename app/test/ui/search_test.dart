import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/search_result_row.dart';
import 'package:blackholecast/ui/podcast/episode_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const debounce = Duration(milliseconds: 400);

Future<void> openSearch(WidgetTester tester) async {
  await openTab(tester, ShellTab.search);
}

Future<void> type(WidgetTester tester, String text) =>
    tester.enterText(find.byKey(const ValueKey('search-field')), text);

Future<void> typeAndSearch(WidgetTester tester, String text) async {
  await type(tester, text);
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

Finder resultSubscribe(String title) => find.descendant(
  of: find.widgetWithText(SearchResultRow, title),
  matching: find.text(l10n.searchFollow),
);

const rss =
    '<rss version="2.0"><channel><title>Alpha</title><item><title>Pilot</title>'
    '<guid>g1</guid><enclosure url="https://cdn.example.com/p.mp3" '
    'type="audio/mpeg" length="1"/></item></channel></rss>';

FeedFetcher fetcherReturning(
  Future<http.Response> Function(http.Request) handler,
) => FeedFetcher(client: MockClient(handler), userAgent: 'test');

void main() {
  testWidgets('the Search tab opens a screen titled "Search", no app bar', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Search'),
      ),
      findsOneWidget,
    );
    await openSearch(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('search-title'))).data,
      'Search',
    );
    expect(find.byType(AppBar), findsNothing);
  });

  group('search', () {
    testWidgets(
      'waits for the debounce, then searches once for the last text',
      (tester) async {
        final search = FakeSearchRepository([resultOf('Batman')]);
        await pumpApp(
          tester,
          FakePodcastRepository(),
          overrides: [searchRepositoryProvider.overrideWithValue(search)],
        );
        await openSearch(tester);
        await type(tester, 'bat');
        await tester.pump(const Duration(milliseconds: 300));
        await type(tester, 'batman');
        await tester.pump(const Duration(milliseconds: 300));
        expect(search.queries, isEmpty);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(search.queries, ['batman']);
        expect(find.text('Batman'), findsOneWidget);
      },
    );

    testWidgets('lists cover, title and author', (tester) async {
      final search = FakeSearchRepository([
        resultOf('Alpha', author: 'Al', episodeCount: 12),
        resultOf('Beta', episodeCount: 1),
      ]);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'a podcast');

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Al'), findsOneWidget);
      expect(find.byIcon(Icons.podcasts), findsNWidgets(2));
    });

    testWidgets('shows placeholder rows while searching', (tester) async {
      final gate = Completer<void>();
      final search = FakeSearchRepository()..gate = gate.future;
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await type(tester, 'batman');
      await tester.pump(debounce);
      await tester.pump();

      expect(find.byType(SearchSkeleton), findsOneWidget);
      gate.complete();
      // Bounded: a queued download animates for as long as it is shown.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SearchSkeleton), findsNothing);
    });

    testWidgets('no results names the query', (tester) async {
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [
          searchRepositoryProvider.overrideWithValue(FakeSearchRepository()),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'zzz');

      expect(find.text(l10n.searchNoResultsFor('zzz')), findsOneWidget);
    });

    testWidgets('a failed search shows the offline message and Retry works', (
      tester,
    ) async {
      final search = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.network, 'x');
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'zzz');

      expect(find.text(l10n.searchErrorNetwork), findsOneWidget);
      expect(find.textContaining('No podcasts found'), findsNothing);

      search
        ..error = null
        ..results = [resultOf('Zed')];
      await tester.tap(find.text(l10n.searchRetry));
      await tester.pumpAndSettle();
      expect(find.text('Zed'), findsOneWidget);
      expect(find.text(l10n.searchErrorNetwork), findsNothing);
    });

    testWidgets('a rejected query shows the validation message', (
      tester,
    ) async {
      final search = FakeSearchRepository()
        ..error = const SearchException(SearchErrorKind.invalidQuery, 'x');
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'zzz');

      expect(find.text(l10n.searchErrorInvalid), findsOneWidget);
    });

    testWidgets('clearing the text clears the results without searching', (
      tester,
    ) async {
      final search = FakeSearchRepository([resultOf('Batman')]);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'batman');
      await type(tester, '   ');
      await tester.pump(debounce);
      await tester.pumpAndSettle();

      expect(search.queries, ['batman']);
      expect(find.text('Batman'), findsNothing);
      expect(find.textContaining('No podcasts found'), findsNothing);
    });

    testWidgets('text that looks like a URL does not search', (tester) async {
      final search = FakeSearchRepository();
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      for (final text in [
        'https://example.com/feed.xml',
        'example.com/feed.xml',
        'feed://example.com/x',
      ]) {
        await typeAndSearch(tester, text);
      }
      expect(search.queries, isEmpty);
    });

    testWidgets('a URL still subscribes with the Add button', (tester) async {
      final repo = FakePodcastRepository();
      await pumpApp(
        tester,
        repo,
        overrides: [
          searchRepositoryProvider.overrideWithValue(FakeSearchRepository()),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'example.com/feed.xml');
      await tester.tap(find.widgetWithText(FilledButton, l10n.searchAddButton));
      await tester.pumpAndSettle();

      expect(
        repo.subscribeCalls.single.feedUrl.toString(),
        'https://example.com/feed.xml',
      );
    });

    testWidgets('Follow on a result shows progress, then opens the podcast', (
      tester,
    ) async {
      final gate = Completer<void>();
      final repo = FakePodcastRepository()
        ..gate = gate.future
        ..result = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
      final search = FakeSearchRepository([resultOf('Alpha')]);
      await pumpApp(
        tester,
        repo,
        overrides: [
          searchRepositoryProvider.overrideWithValue(search),
          feedFetcherProvider.overrideWithValue(
            fetcherReturning((_) async => http.Response(rss, 200)),
          ),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');
      await tester.tap(resultSubscribe('Alpha'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        repo.subscribeCalls.single.feedUrl.toString(),
        'https://example.com/alpha.xml',
      );
      expect(repo.subscribeCalls.single.credentials, isNull);
      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Pilot'), findsOneWidget);
    });

    testWidgets('a failed subscribe shows the feed error and keeps the list', (
      tester,
    ) async {
      final repo = FakePodcastRepository()
        ..error = const FeedFetchException(FeedFetchErrorKind.notAFeed, 'x');
      await pumpApp(
        tester,
        repo,
        overrides: [
          searchRepositoryProvider.overrideWithValue(
            FakeSearchRepository([resultOf('Alpha')]),
          ),
          feedFetcherProvider.overrideWithValue(
            fetcherReturning((_) async => http.Response(rss, 200)),
          ),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');
      await tester.tap(resultSubscribe('Alpha'));
      await tester.pumpAndSettle();

      expect(find.text(l10n.feedErrorNotAFeed), findsOneWidget);
      expect(resultSubscribe('Alpha'), findsOneWidget);
    });

    testWidgets('already-followed results show "Following" and no button', (
      tester,
    ) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      final search = FakeSearchRepository([
        resultOf('Alpha', feedUrl: 'HTTPS://Example.com:443/alpha.xml'),
        resultOf('Beta'),
      ]);
      await pumpApp(
        tester,
        repo,
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'a');

      expect(
        find.descendant(
          of: find.widgetWithText(SearchResultRow, 'Alpha'),
          matching: find.text(l10n.searchFollowing),
        ),
        findsOneWidget,
      );
      expect(resultSubscribe('Alpha'), findsNothing);
      expect(resultSubscribe('Beta'), findsOneWidget);
    });
  });

  group('duplicates', () {
    testWidgets('a feed returned several times is listed once', (tester) async {
      final search = FakeSearchRepository([
        resultOf('Alpha', feedUrl: 'https://example.com/a.xml'),
        resultOf('Alpha', feedUrl: 'HTTPS://example.com:443/a.xml'),
        resultOf('Beta'),
      ]);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');

      expect(find.widgetWithText(SearchResultRow, 'Alpha'), findsOneWidget);
      expect(find.widgetWithText(SearchResultRow, 'Beta'), findsOneWidget);
    });

    testWidgets('only the subscribing row shows progress', (tester) async {
      final gate = Completer<void>();
      final repo = FakePodcastRepository()..gate = gate.future;
      final search = FakeSearchRepository([
        resultOf('Alpha'),
        resultOf('Beta'),
      ]);
      await pumpApp(
        tester,
        repo,
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'a');
      await tester.tap(resultSubscribe('Alpha'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(resultSubscribe('Beta'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
    });
  });

  group('URL controls', () {
    testWidgets('search text shows only results, no Subscribe or toggle', (
      tester,
    ) async {
      final search = FakeSearchRepository([resultOf('Alpha')]);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');

      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(resultSubscribe('Alpha'), findsOneWidget);
    });

    testWidgets('turning the text into a URL brings the controls back', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [
          searchRepositoryProvider.overrideWithValue(FakeSearchRepository()),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');
      expect(find.byType(SwitchListTile), findsNothing);
      await type(tester, 'example.com/a.xml');
      await tester.pump();

      expect(find.byType(SwitchListTile), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
    });
  });

  group('preview', () {
    Future<FakePodcastRepository> openPreview(
      WidgetTester tester, {
      FakeEpisodePlayer? player,
      List<Uri>? requested,
      FakeDownloadManager? downloads,
      FakePodcastRepository? repository,
      String locale = 'en',
    }) async {
      final repo =
          repository ??
          (FakePodcastRepository()
            ..result = podcastOf('Alpha', episodes: [episodeOf('Stored')]));
      await pumpApp(
        tester,
        repo,
        player: player,
        downloads: downloads,
        locale: locale,
        overrides: [
          searchRepositoryProvider.overrideWithValue(
            FakeSearchRepository([resultOf('Alpha', author: 'Al')]),
          ),
          feedFetcherProvider.overrideWithValue(
            fetcherReturning((request) async {
              requested?.add(request.url);
              return http.Response(rss, 200);
            }),
          ),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('tapping a result shows the podcast screen without '
        'subscribing: Follow, and an episode row with Play', (tester) async {
      final requested = <Uri>[];
      final repo = await openPreview(tester, requested: requested);

      expect(requested.single.toString(), 'https://example.com/alpha.xml');
      expect(find.byType(EpisodeRow), findsOneWidget);
      expect(find.text('Pilot'), findsOneWidget);
      expect(find.byKey(const ValueKey('play-g1')), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, l10n.searchFollow),
        findsOneWidget,
      );
      expect(repo.subscribeCalls, isEmpty);
    });

    testWidgets('the preview hides what needs a followed podcast', (
      tester,
    ) async {
      await openPreview(tester);

      expect(find.byKey(const ValueKey('podcast-settings')), findsNothing);
      expect(find.byTooltip(l10n.moreOptions), findsNothing);
      expect(find.byTooltip(l10n.episodeSelect), findsNothing);
      expect(find.byKey(const ValueKey('episode-tabs')), findsNothing);
      expect(find.byKey(const ValueKey('episode-sort')), findsOneWidget);
      expect(find.text(l10n.unsubscribe), findsNothing);
    });

    testWidgets('the preview row has the download button; tapping it explains '
        'why following comes first (es)', (tester) async {
      final es = lookupAppLocalizations(const Locale('es'));
      final downloads = FakeDownloadManager();
      await openPreview(tester, downloads: downloads, locale: 'es');
      expect(find.byKey(const ValueKey('download-g1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('download-g1')));
      await tester.pumpAndSettle();

      expect(find.text('Para descargar, sigue el podcast'), findsOneWidget);
      expect(
        find.text(
          'Las descargas se guardan con los podcasts que sigues. Al seguirlo, '
          'sus episodios nuevos aparecerán en tu biblioteca. Puedes dejar de '
          'seguirlo cuando quieras; sus descargas se borrarán.',
        ),
        findsOneWidget,
      );
      expect(find.text(es.previewDownloadConfirm), findsOneWidget);
      expect(find.text('Seguir y descargar'), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget);
      expect(downloads.enqueueCalls, isEmpty);
    });

    testWidgets('Cancel in that dialog follows and downloads nothing', (
      tester,
    ) async {
      final downloads = FakeDownloadManager();
      final repo = await openPreview(tester, downloads: downloads);
      await tester.tap(find.byKey(const ValueKey('download-g1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dialogCancel));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.subscribeCalls, isEmpty);
      expect(downloads.enqueueCalls, isEmpty);
      expect(find.widgetWithText(FilledButton, l10n.searchFollow), findsOne);
    });

    testWidgets('Follow and download follows first, then enqueues that '
        'episode once', (tester) async {
      final downloads = FakeDownloadManager();
      final gate = Completer<void>();
      final repo = FakePodcastRepository()
        ..result = podcastOf('Alpha', episodes: [episodeOf('g1')])
        ..gate = gate.future;
      await openPreview(tester, downloads: downloads, repository: repo);
      await tester.tap(find.byKey(const ValueKey('download-g1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.previewDownloadConfirm));
      await tester.pump();

      expect(repo.subscribeCalls, hasLength(1));
      expect(downloads.enqueueCalls, isEmpty);
      gate.complete();
      // Bounded: a queued download animates for as long as it is shown.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(downloads.enqueueCalls, hasLength(1));
      expect(downloads.enqueueCalls.single.$2.guid, 'g1');
      expect(find.byKey(const ValueKey('podcast-settings')), findsOneWidget);
    });

    testWidgets('a failed follow shows the feed error and downloads nothing', (
      tester,
    ) async {
      final downloads = FakeDownloadManager();
      final repo = FakePodcastRepository()
        ..error = const FeedFetchException(FeedFetchErrorKind.network, 'x');
      await openPreview(tester, downloads: downloads, repository: repo);
      await tester.tap(find.byKey(const ValueKey('download-g1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.previewDownloadConfirm));
      await tester.pumpAndSettle();

      expect(find.text(l10n.feedErrorNetwork), findsOneWidget);
      expect(downloads.enqueueCalls, isEmpty);
      expect(find.byKey(const ValueKey('podcast-settings')), findsNothing);
    });

    testWidgets('Play in the preview plays that episode, not following', (
      tester,
    ) async {
      final player = FakeEpisodePlayer();
      final repo = await openPreview(tester, player: player);
      await tester.tap(find.byKey(const ValueKey('play-g1')));
      await tester.pumpAndSettle();

      expect(player.playCalls.single.$2.guid, 'g1');
      expect(repo.subscribeCalls, isEmpty);
    });

    testWidgets('Follow subscribes and the screen becomes the followed one', (
      tester,
    ) async {
      final repo = await openPreview(tester);
      await tester.tap(find.widgetWithText(FilledButton, l10n.searchFollow));
      await tester.pumpAndSettle();

      expect(
        repo.subscribeCalls.single.feedUrl.toString(),
        'https://example.com/alpha.xml',
      );
      expect(find.text('Stored'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byKey(const ValueKey('podcast-settings')), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.moreOptions));
      await tester.pumpAndSettle();
      expect(find.text(l10n.unsubscribe), findsOneWidget);
    });

    testWidgets('a feed that cannot be fetched shows the feed error', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [
          searchRepositoryProvider.overrideWithValue(
            FakeSearchRepository([resultOf('Alpha')]),
          ),
          feedFetcherProvider.overrideWithValue(
            _FailingFetcher(FeedFetchErrorKind.notFound),
          ),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();

      expect(find.text(l10n.feedErrorNotFound), findsOneWidget);
    });

    testWidgets('shows progress while the feed loads', (tester) async {
      final gate = Completer<http.Response>();
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [
          searchRepositoryProvider.overrideWithValue(
            FakeSearchRepository([resultOf('Alpha')]),
          ),
          feedFetcherProvider.overrideWithValue(
            fetcherReturning((_) => gate.future),
          ),
        ],
      );
      await openSearch(tester);
      await typeAndSearch(tester, 'alpha');
      await tester.tap(find.text('Alpha'));
      await tester.pump();
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      gate.complete(http.Response(rss, 200));
      await tester.pumpAndSettle();
      expect(find.text('Pilot'), findsOneWidget);
    });
  });
}

/// Fails like a real fetcher, without the timers of a real response stream.
class _FailingFetcher extends FeedFetcher {
  _FailingFetcher(this.kind)
    : super(
        client: MockClient((_) async => http.Response('', 500)),
        userAgent: 'test',
      );

  final FeedFetchErrorKind kind;

  @override
  Future<FeedFetchResult> fetch(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedValidators? validators,
    int maxEpisodes = defaultEpisodeCap,
  }) async => throw FeedFetchException(kind, 'boom');
}
