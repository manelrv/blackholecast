import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/add_podcast/add_podcast_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_preview_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/fake_search_repository.dart';
import '../../support/pump_app.dart';

const _rss =
    '<rss version="2.0"><channel><title>Alpha</title><item><title>Pilot</title>'
    '<guid>g1</guid><enclosure url="https://cdn.example.com/p.mp3" '
    'type="audio/mpeg" length="1"/></item></channel></rss>';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  /// Opens the add flow as the Search tab root ([onSubscribed]) or as a pushed
  /// route that pops with the podcast, and follows a result from its preview.
  Future<FakePodcastRepository> followFromPreview(
    WidgetTester tester, {
    void Function(Podcast)? onSubscribed,
    ValueChanged<Podcast?>? popped,
  }) async {
    final repo = FakePodcastRepository()
      ..result = podcastOf('Alpha', episodes: [episodeOf('Stored')]);
    await pumpApp(
      tester,
      repo,
      overrides: [
        searchRepositoryProvider.overrideWithValue(
          FakeSearchRepository([resultOf('Alpha')]),
        ),
        feedFetcherProvider.overrideWithValue(
          FeedFetcher(
            client: MockClient((_) async => http.Response(_rss, 200)),
            userAgent: 'test',
          ),
        ),
      ],
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    final route = navigator.push<Podcast>(
      MaterialPageRoute(
        builder: (_) => AddPodcastScreen(onSubscribed: onSubscribed),
      ),
    );
    route.then(popped ?? (_) {});
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('search-field')).last,
      'alpha',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha').last);
    await tester.pumpAndSettle();
    expect(find.byType(PodcastPreviewScreen), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.searchFollow));
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets('following from the preview hands the podcast to the add '
      'flow, which closes the preview', (tester) async {
    final received = <Podcast>[];
    await followFromPreview(tester, onSubscribed: received.add);

    expect(received.map((p) => p.title), ['Alpha']);
    expect(find.byType(PodcastPreviewScreen), findsNothing);
  });

  testWidgets('following from the preview in an add flow that is a pushed '
      'route pops that route with the podcast', (tester) async {
    final popped = <Podcast?>[];
    await followFromPreview(tester, popped: popped.add);

    expect(popped.map((p) => p?.title), ['Alpha']);
    expect(find.byType(AddPodcastScreen), findsNothing);
  });
}
