import 'package:blackholecast/domain/local_files.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';
import 'my_files_menu_test.dart' show openMenu;

/// S7 "Add files to the queue next to episodes": the row menu of My files.
void main() {
  late FakeQueueRepository queue;
  late FakeEpisodePlayer player;

  Future<void> open(WidgetTester tester) async {
    queue = FakeQueueRepository();
    player = FakeEpisodePlayer();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      localFiles: FakeLocalFileLibrary([
        localFileOf('a', title: 'Tune'),
        localFileOf('b', title: 'Talk'),
      ]),
      queue: queue,
      player: player,
    );
    await openMyFilesOver(tester);
  }

  List<String> queued() => [for (final e in queue.current) e.episode.guid];

  testWidgets('Play next puts the file first, Add to end puts it last, and '
      'each says so', (tester) async {
    await open(tester);
    await openMenu(tester, 'a');
    await tester.tap(find.text(l10n.episodeMenuAddLast));
    await tester.pumpAndSettle();
    expect(find.text(l10n.queueAddedLast), findsOneWidget);

    await openMenu(tester, 'b');
    await tester.tap(find.text(l10n.episodeMenuPlayNext));
    await tester.pumpAndSettle();
    expect(find.text(l10n.queueAddedNext), findsOneWidget);

    expect(queued(), ['b', 'a']);
    expect(queue.current.first.podcast.feedUrl, localFilesFeedUrl);
  });

  testWidgets('the file that plays now cannot be queued', (tester) async {
    await open(tester);
    final file = localFileOf('a', title: 'Tune');
    await player.play(file.podcast, file.episode);
    await tester.pump();
    await openMenu(tester, 'a');
    expect(find.text(l10n.episodeMenuPlayNext), findsNothing);
    expect(find.text(l10n.episodeMenuAddLast), findsNothing);
    expect(find.text(l10n.myFilesRename), findsOneWidget);
  });
}
