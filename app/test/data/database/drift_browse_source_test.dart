import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_browse_source.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/database/drift_smart_list_repository.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'drift_queue_repository_test.dart' show subscribeAll;

Episode ep(String guid) => Episode(
  guid: guid,
  title: 'Episode $guid',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3')),
);

void main() {
  late AppDatabase db;
  late DriftBrowseSource source;
  late DriftQueueRepository queue;
  late DriftEpisodeStateRepository states;
  late DriftSmartListRepository lists;
  final podcast = Podcast(
    feedUrl: Uri.parse('https://show.test/feed'),
    title: 'Show',
    episodes: [ep('a'), ep('b')],
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final podcasts = await subscribeAll(db, [podcast]);
    queue = DriftQueueRepository(db);
    states = DriftEpisodeStateRepository(db);
    lists = DriftSmartListRepository(db);
    source = DriftBrowseSource(
      db: db,
      podcasts: podcasts,
      queue: queue,
      states: states,
    );
  });
  tearDown(() => db.close());

  test('loads the subscriptions, queue, started episodes and lists', () async {
    final stored = (await db.select(db.podcasts).get()).single;
    expect(stored.title, 'Show');
    final subscribed = (await source.load()).subscriptions.single;
    await queue.addLast(subscribed, subscribed.episodes.first);
    await states.savePosition(
      subscribed.feedUrl,
      subscribed.episodes.last.guid,
      const Duration(minutes: 1),
    );
    await lists.create(
      name: 'Everything',
      colour: SmartListColour.sky,
      definition: const SmartListDefinition(
        states: [SmartListState.unplayed, SmartListState.inProgress],
      ),
    );

    final data = await source.load();
    final tree = BrowseTree(
      data,
      BrowseStrings(
        upNext: 'Up Next',
        continueListening: 'Continue',
        library: 'Library',
        lists: 'Lists',
        episodeCount: (n) => '$n',
      ),
    );
    expect(tree.children('tab:up_next'), hasLength(1));
    expect(tree.children('tab:continue'), hasLength(1));
    expect(tree.children('tab:library')!.single.title, 'Show');
    final list = tree.children('tab:lists')!.single;
    expect(list.title, 'Everything');
    expect(tree.children(list.id), hasLength(2));
  });

  test('fires when the queue changes', () async {
    final events = <void>[];
    final sub = source.changes.listen(events.add);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final before = events.length;
    final subscribed = (await source.load()).subscriptions.single;
    await queue.addLast(subscribed, subscribed.episodes.first);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events.length, greaterThan(before));
    await sub.cancel();
  });
}
