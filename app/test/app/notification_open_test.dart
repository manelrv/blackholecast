import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/home/new_episodes.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_new_episode_notifier.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final _alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('one', duration: const Duration(minutes: 30)),
    episodeOf('two', duration: const Duration(minutes: 30)),
  ],
);

Future<FakeNewEpisodeNotifier> _open(
  WidgetTester tester, {
  ({String? payload})? launchedBy,
  ShellTab tab = ShellTab.library,
}) async {
  final notifier = FakeNewEpisodeNotifier()..launchedBy = launchedBy;
  await pumpApp(
    tester,
    FakePodcastRepository([_alpha]),
    notifier: notifier,
    tab: tab,
  );
  return notifier;
}

void main() {
  final one = browseEpisodeId(_alpha.feedUrl, 'two');

  testWidgets('tap on a one-episode notification opens its detail', (
    tester,
  ) async {
    final notifier = await _open(tester);
    notifier.tap(one);
    await tester.pumpAndSettle();
    final detail = tester.widget<EpisodeDetailScreen>(
      find.byType(EpisodeDetailScreen),
    );
    expect(detail.episode.guid, 'two');
    expect(detail.podcast.feedUrl, _alpha.feedUrl);
    expect(find.byType(NewEpisodesScreen), findsNothing);
  });

  testWidgets('launch from a one-episode notification opens its detail', (
    tester,
  ) async {
    await _open(tester, launchedBy: (payload: one), tab: ShellTab.home);
    await tester.pumpAndSettle();
    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
  });

  testWidgets('tap on a several-episodes notification opens new episodes', (
    tester,
  ) async {
    final notifier = await _open(tester);
    notifier.tap(null);
    await tester.pumpAndSettle();
    expect(find.byType(NewEpisodesScreen), findsOneWidget);
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });

  testWidgets('launch from a several-episodes notification opens new', (
    tester,
  ) async {
    await _open(tester, launchedBy: (payload: null), tab: ShellTab.home);
    await tester.pumpAndSettle();
    expect(find.byType(NewEpisodesScreen), findsOneWidget);
  });

  testWidgets('a stale or unknown target falls back to new episodes', (
    tester,
  ) async {
    final notifier = await _open(tester);
    // Unsubscribed podcast, deleted episode, and ids that are not ours.
    notifier.tap(browseEpisodeId(Uri.parse('https://gone.example/f'), 'x'));
    await tester.pumpAndSettle();
    expect(find.byType(NewEpisodesScreen), findsOneWidget);
    notifier.tap(browseEpisodeId(_alpha.feedUrl, 'deleted'));
    await tester.pumpAndSettle();
    expect(find.byType(NewEpisodesScreen), findsOneWidget);
    notifier.tap('garbage');
    await tester.pumpAndSettle();
    expect(find.byType(NewEpisodesScreen), findsOneWidget);
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });
}
