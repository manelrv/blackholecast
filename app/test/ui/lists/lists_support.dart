import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../../support/fake_smart_list_repository.dart';
import '../../support/pump_app.dart';

final listsNow = DateTime.utc(2026, 11, 25, 12);

final alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf(
      'A1',
      duration: const Duration(minutes: 30),
      publishedAt: DateTime.utc(2026, 11, 24),
    ),
    episodeOf(
      'A2',
      duration: const Duration(minutes: 40),
      publishedAt: DateTime.utc(2026, 11, 20),
    ),
  ],
);
final bravo = podcastOf(
  'Bravo',
  episodes: [
    episodeOf(
      'B1',
      duration: const Duration(minutes: 20),
      publishedAt: DateTime.utc(2026, 11, 22),
    ),
  ],
);

const listId = '11111111-1111-4111-8111-111111111111';

SmartList listOf({
  String id = listId,
  String name = 'Morning',
  SmartListColour colour = SmartListColour.sky,
  SmartListDefinition definition = const SmartListDefinition(),
}) => SmartList(id: id, name: name, colour: colour, definition: definition);

class ListsSetup {
  ListsSetup(this.lists, this.queue, this.player, this.states);
  final FakeSmartListRepository lists;
  final FakeQueueRepository queue;
  final FakeEpisodePlayer player;
  final FakeEpisodeStateRepository states;
}

/// The Home tab (which holds the lists row) with [alpha] and [bravo] subscribed and [lists] stored.
Future<ListsSetup> openHomeWith(
  WidgetTester tester, {
  List<SmartList> lists = const [],
  List<(Podcast, Episode)>? queued,
  String locale = 'en',
  Size? size,
  FolderRepository? folders,
  List<Override> overrides = const [],
  List<Podcast>? podcasts,
  DateTime Function()? clock,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final repo = FakeSmartListRepository(lists);
  final queue = FakeQueueRepository([...?queued]);
  final player = FakeEpisodePlayer();
  final states = FakeEpisodeStateRepository();
  await pumpApp(
    tester,
    FakePodcastRepository(podcasts ?? [alpha, bravo]),
    smartLists: repo,
    folders: folders,
    queue: queue,
    player: player,
    episodeStates: states,
    locale: locale,
    tab: ShellTab.home,
    overrides: [
      smartListClockProvider.overrideWithValue(clock ?? () => listsNow),
      ...overrides,
    ],
  );
  return ListsSetup(repo, queue, player, states);
}

Future<void> openListScreen(WidgetTester tester, [String id = listId]) async {
  await tester.tap(find.byKey(ValueKey('smart-list-$id')));
  await tester.pumpAndSettle();
}
