import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/local_file_samples.dart';
import '../support/pump_app.dart';

/// S7 of `odd/tasks/i42-local-audio.md`: a file of My files in the Up Next
/// screen, next to episodes.
void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final file = localFileOf('a', title: 'Lecture', artist: 'Prof');
  final show = podcastOf('Show', episodes: [episodeOf('E1')]);

  late FakeQueueRepository queue;
  late FakeEpisodePlayer player;

  Future<void> open(WidgetTester tester) async {
    queue = FakeQueueRepository([
      (file.podcast, file.episode),
      (show, show.episodes.single),
    ]);
    player = FakeEpisodePlayer();
    await pumpApp(
      tester,
      FakePodcastRepository([show]),
      queue: queue,
      player: player,
    );
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const QueueScreen()));
    await tester.pumpAndSettle();
  }

  Finder row(String title) => find.widgetWithText(ListTile, title);

  testWidgets('the file shows in order and a tap plays it and takes it out of '
      'the queue', (tester) async {
    await open(tester);
    expect(row('Lecture'), findsOneWidget);
    expect(row('E1'), findsOneWidget);
    await tester.tap(row('Lecture'));
    await tester.pumpAndSettle();
    expect(player.playCalls.single.$1.feedUrl, localFilesFeedUrl);
    expect(player.playCalls.single.$2.guid, 'a');
    expect(queue.current.map((e) => e.episode.guid), ['E1']);
  });

  testWidgets('its menu is the queue\'s own, with no download or details', (
    tester,
  ) async {
    await open(tester);
    await tester.longPress(row('Lecture'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.queueMenuMoveToEnd), findsOneWidget);
    expect(find.text(l10n.queueMenuRemove), findsOneWidget);
    expect(find.text(l10n.episodeMenuMarkPlayed), findsOneWidget);
    expect(find.text(l10n.episodeDownload), findsNothing);
    expect(find.text(l10n.episodeMenuDetails), findsNothing);
    expect(find.text(l10n.episodeMenuArchive), findsNothing);
  });

  testWidgets('an episode of a podcast keeps its full menu', (tester) async {
    await open(tester);
    await tester.longPress(row('E1'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.episodeDownload), findsOneWidget);
    expect(find.text(l10n.episodeMenuDetails), findsOneWidget);
  });
}
