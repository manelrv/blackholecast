import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';

/// Review advisory (L5): lists must not be re-evaluated on every position
/// save while an episode plays.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final feed = Uri.parse('https://a.example/feed.xml');
  final now = DateTime.utc(2026, 11, 25, 12);
  Episode ep(String guid) => Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
    duration: const Duration(minutes: 30),
    publishedAt: now.subtract(const Duration(days: 1)),
  );

  late AppDatabase db;
  late FakeEpisodeStateRepository states;
  late ProviderContainer container;
  var evaluations = 0;

  setUp(() {
    evaluations = 0;
    db = AppDatabase(NativeDatabase.memory());
    states = FakeEpisodeStateRepository();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        podcastRepositoryProvider.overrideWithValue(
          FakePodcastRepository([
            Podcast(feedUrl: feed, title: 'Show', episodes: [ep('a'), ep('b')]),
          ]),
        ),
        episodeStateRepositoryProvider.overrideWithValue(states),
        downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
        smartListClockProvider.overrideWithValue(() => now),
        smartListEvaluationHookProvider.overrideWithValue(() => evaluations++),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> listen() async {
    await container
        .read(smartListRepositoryProvider)
        .create(
          name: 'All',
          colour: SmartListColour.sky,
          definition: const SmartListDefinition(
            states: [SmartListState.unplayed, SmartListState.inProgress],
          ),
        );
    container.listen(smartListCountsProvider, (_, _) {});
    container.listen(smartListTotalsProvider, (_, _) {});
    await settle();
  }

  test('a position-only change does not evaluate any list again', () async {
    states.seed(feed, 'a', const EpisodeState(position: Duration(seconds: 10)));
    await listen();
    expect(evaluations, greaterThan(0));
    final before = evaluations;

    for (var s = 11; s < 20; s++) {
      await states.savePosition(feed, 'a', Duration(seconds: s));
      await settle();
    }

    expect(evaluations, before);
  });

  test('a change a list depends on evaluates it again', () async {
    await listen();
    var last = evaluations;

    // Started: saved position from zero to something.
    await states.savePosition(feed, 'a', const Duration(seconds: 5));
    await settle();
    expect(evaluations, greaterThan(last));
    last = evaluations;

    await states.markPlayed(feed, 'a');
    await settle();
    expect(evaluations, greaterThan(last));
    last = evaluations;

    await states.archive(feed, 'b');
    await settle();
    expect(evaluations, greaterThan(last));
    expect(container.read(smartListCountsProvider).value!.values, [0]);
  });
}
