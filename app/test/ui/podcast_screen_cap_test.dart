import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

Podcast capped({int? total = 9999, int? cap = 1000}) => Podcast(
  feedUrl: Uri.parse('https://example.com/bigshow.xml'),
  title: 'Bigshow',
  episodes: [episodeOf('one'), episodeOf('two')],
  totalEpisodes: total,
  episodeCap: cap,
);

Future<void> open(
  WidgetTester tester,
  Podcast podcast,
  String locale, {
  FakePodcastRepository? repository,
}) async {
  await pumpApp(
    tester,
    repository ?? FakePodcastRepository([podcast]),
    locale: locale,
  );
  await tester.tap(libraryPodcast(podcast.title));
  await tester.pumpAndSettle();
}

void main() {
  const notices = {
    'en': 'This podcast has 9,999 episodes. Showing the 1,000 most recent.',
    'es':
        'Este podcast tiene 9.999 episodios. Se muestran los 1.000 más '
        'recientes.',
    'ca':
        'Aquest podcast té 9.999 episodis. Es mostren els 1.000 més '
        'recents.',
  };
  notices.forEach((locale, text) {
    testWidgets('a capped podcast says how many episodes it has and how many '
        'are shown ($locale, S3)', (tester) async {
      await open(tester, capped(), locale);
      expect(find.text(text), findsOneWidget);
    });
  });

  testWidgets('a podcast that is not capped has no notice (S6)', (
    tester,
  ) async {
    await open(tester, capped(total: null, cap: null), 'en');
    expect(find.textContaining('most recent'), findsNothing);
  });

  group('load more (S5)', () {
    const buttons = {
      'en': 'Load 1,000 more episodes',
      'es': 'Cargar 1.000 episodios más',
      'ca': 'Carrega 1.000 episodis més',
    };
    buttons.forEach((locale, text) {
      testWidgets('a capped podcast ends its list with the button ($locale)', (
        tester,
      ) async {
        await open(tester, capped(), locale);
        await tester.scrollUntilVisible(
          find.text(text),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text(text), findsOneWidget);
      });
    });

    testWidgets('a podcast that is not capped has no button', (tester) async {
      await open(tester, capped(total: null, cap: null), 'en');
      expect(find.text(buttons['en']!), findsNothing);
    });

    testWidgets('tapping it asks for more of that podcast; once everything '
        'fits the button and the notice go away', (tester) async {
      final podcast = capped();
      final repository = FakePodcastRepository([podcast])
        ..loadedMorePodcast = Podcast(
          feedUrl: podcast.feedUrl,
          title: podcast.title,
          episodes: [episodeOf('one'), episodeOf('two'), episodeOf('three')],
        );
      await open(tester, podcast, 'en', repository: repository);

      await tester.scrollUntilVisible(
        find.text(buttons['en']!),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text(buttons['en']!));
      await tester.pumpAndSettle();

      expect(repository.loadMoreCalls, [podcast.feedUrl]);
      expect(find.text(buttons['en']!), findsNothing);
      expect(find.textContaining('most recent'), findsNothing);
      expect(find.text('three'), findsOneWidget);
    });

    testWidgets(
      'while it loads there is no button to tap twice, and a failure says '
      'why and leaves the button',
      (tester) async {
        final podcast = capped();
        final gate = Completer<void>();
        final repository = FakePodcastRepository([podcast])
          ..loadMoreGate = gate.future
          ..loadMoreFailure = const FeedFetchException(
            FeedFetchErrorKind.timeout,
            'x',
          );
        await open(tester, podcast, 'en', repository: repository);
        await tester.scrollUntilVisible(
          find.text(buttons['en']!),
          200,
          scrollable: find.byType(Scrollable).last,
        );

        await tester.tap(find.text(buttons['en']!));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text(buttons['en']!), findsNothing);
        expect(repository.loadMoreCalls, hasLength(1));

        gate.complete();
        await tester.pumpAndSettle();
        expect(
          find.text('The server took too long to answer. Try again later.'),
          findsOneWidget,
        );
        expect(find.text(buttons['en']!), findsOneWidget);
      },
    );
  });
}
