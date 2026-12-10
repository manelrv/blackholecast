import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

Podcast capped({int? total = 9999, int? cap = 1000}) => Podcast(
  feedUrl: Uri.parse('https://example.com/bigshow.xml'),
  title: 'Bigshow',
  episodes: [episodeOf('one'), episodeOf('two')],
  totalEpisodes: total,
  episodeCap: cap,
);

Future<void> open(WidgetTester tester, Podcast podcast, String locale) async {
  await pumpApp(tester, FakePodcastRepository([podcast]), locale: locale);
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
}
