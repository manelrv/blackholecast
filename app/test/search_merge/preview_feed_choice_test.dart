import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';

String feed(String episode, String date) =>
    '''<?xml version="1.0"?><rss version="2.0"><channel><title>Show</title>
<item><title>$episode</title><guid>$episode</guid><pubDate>$date</pubDate>
<enclosure url="https://x.test/a.mp3" type="audio/mpeg" length="1"/></item>
</channel></rss>''';

void main() {
  testWidgets(
    'the preview shows and subscribes the feed with the newest episode',
    (tester) async {
      final repo = FakePodcastRepository();
      final fetcher = FeedFetcher(
        userAgent: 'test',
        client: MockClient(
          (request) async => http.Response(
            request.url.host == 'pi.test'
                ? feed('Episode 80', 'Mon, 06 Jun 2022 10:00:00 GMT')
                : feed('Episode 101', 'Wed, 07 Oct 2026 10:00:00 GMT'),
            200,
          ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedFetcherProvider.overrideWithValue(fetcher),
            podcastRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PodcastPreviewScreen(
              result: SearchResult(
                feedUrl: Uri.parse('https://pi.test/f.xml'),
                title: 'Show',
                source: SearchSource.server,
                alternateFeedUrls: [Uri.parse('https://it.test/f.xml')],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Episode 101'), findsOneWidget);
      expect(find.text('Episode 80'), findsNothing);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(
        repo.subscribeCalls.single.feedUrl.toString(),
        'https://it.test/f.xml',
      );
    },
  );

  testWidgets('an iVoox result is previewed and subscribed at its webFeed', (
    tester,
  ) async {
    final repo = FakePodcastRepository();
    final client = MockClient((request) async {
      final url = request.url.toString();
      if (url == 'https://www.ivoox.com/podcast_sq_f19_1.html') {
        return http.Response(
          '<script type="application/ld+json">'
          '{"webFeed":"https://omny.test/f.rss"}</script>',
          200,
        );
      }
      return http.Response(
        url == 'https://omny.test/f.rss'
            ? feed('Episode 200', 'Wed, 07 Oct 2026 10:00:00 GMT')
            : feed('Episode 29', 'Mon, 06 Jun 2022 10:00:00 GMT'),
        200,
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          httpClientProvider.overrideWithValue(client),
          feedFetcherProvider.overrideWithValue(
            FeedFetcher(userAgent: 'test', client: client),
          ),
          podcastRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PodcastPreviewScreen(
            result: SearchResult(
              feedUrl: Uri.parse(
                'https://feeds.ivoox.com/feed_fg_f19_filtro_1.xml',
              ),
              title: 'Show',
              source: SearchSource.server,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Episode 200'), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(
      repo.subscribeCalls.single.feedUrl.toString(),
      'https://omny.test/f.rss',
    );
  });
}
