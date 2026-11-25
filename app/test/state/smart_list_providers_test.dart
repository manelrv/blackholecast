import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_smart_list_repository.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final feed = Uri.parse('https://a.example/feed.xml');
  final now = DateTime.utc(2026, 11, 25, 12);
  Episode ep(String guid, {int minutes = 30, int daysAgo = 1}) => Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
    duration: Duration(minutes: minutes),
    publishedAt: now.subtract(Duration(days: daysAgo)),
  );

  late AppDatabase db;
  late FakeEpisodeStateRepository states;
  late FakeDownloadManager downloads;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    states = FakeEpisodeStateRepository();
    downloads = FakeDownloadManager();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        podcastRepositoryProvider.overrideWithValue(
          FakePodcastRepository([
            Podcast(
              feedUrl: feed,
              title: 'Show',
              episodes: [
                ep('a', daysAgo: 1),
                ep('b', daysAgo: 2),
                ep('c', daysAgo: 3),
              ],
            ),
          ]),
        ),
        episodeStateRepositoryProvider.overrideWithValue(states),
        downloadManagerProvider.overrideWithValue(downloads),
        smartListClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  /// Keeps the provider alive and waits for a value that satisfies [test].
  Future<T> until<T>(
    ProviderListenable<AsyncValue<T>> p,
    bool Function(T) test,
  ) async {
    final sub = container.listen(p, (_, _) {});
    addTearDown(sub.close);
    for (var i = 0; i < 200; i++) {
      final v = container.read(p).value;
      if (v != null && test(v)) return v;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw TestFailure('no matching value, last: ${container.read(p)}');
  }

  List<String> guids(List<SmartListEpisode> l) => [
    for (final e in l) e.episode.guid,
  ];

  test('the repository provider is the drift repository', () {
    expect(
      container.read(smartListRepositoryProvider),
      isA<DriftSmartListRepository>(),
    );
  });

  test('smartListsProvider follows the repository', () async {
    final repo = container.read(smartListRepositoryProvider);
    expect(await until(smartListsProvider, (l) => l.isEmpty), isEmpty);
    await repo.create(
      name: 'One',
      colour: SmartListColour.mist,
      definition: const SmartListDefinition(),
    );
    final lists = await until(smartListsProvider, (l) => l.length == 1);
    expect(lists.single.name, 'One');
  });

  test('smartListEpisodesProvider evaluates and updates live', () async {
    final repo = container.read(smartListRepositoryProvider);
    final list = await repo.create(
      name: 'Unplayed',
      colour: SmartListColour.sky,
      definition: const SmartListDefinition(),
    );
    final p = smartListEpisodesProvider(list.id);
    expect(guids(await until(p, (l) => l.length == 3)), ['a', 'b', 'c']);

    // Played drops out.
    await states.markPlayed(feed, 'b');
    expect(guids(await until(p, (l) => l.length == 2)), ['a', 'c']);

    // Archived drops out; the archive set of the state repository counts.
    await states.archive(feed, 'a');
    expect(guids(await until(p, (l) => l.length == 1)), ['c']);

    // Editing the list re-evaluates.
    await repo.update(
      list.copyWith(
        definition: const SmartListDefinition(
          states: [SmartListState.played],
          sort: SmartListSort.oldest,
        ),
      ),
    );
    expect(
      guids(
        await until(p, (l) => l.length == 1 && l.single.episode.guid == 'b'),
      ),
      ['b'],
    );
  });

  test('downloads count for downloaded only, live', () async {
    final repo = container.read(smartListRepositoryProvider);
    final list = await repo.create(
      name: 'Offline',
      colour: SmartListColour.sage,
      definition: const SmartListDefinition(downloadedOnly: true),
    );
    final p = smartListEpisodesProvider(list.id);
    expect(await until(p, (l) => l.isEmpty), isEmpty);
    downloads.seed(
      EpisodeDownload(
        feedUrl: feed,
        guid: 'c',
        status: DownloadStatus.downloaded,
        createdAt: now,
      ),
    );
    expect(guids(await until(p, (l) => l.isNotEmpty)), ['c']);
  });

  test('the clock decides published within days', () async {
    final repo = container.read(smartListRepositoryProvider);
    final list = await repo.create(
      name: 'Fresh',
      colour: SmartListColour.rose,
      definition: const SmartListDefinition(publishedWithinDays: 2),
    );
    expect(
      guids(
        await until(smartListEpisodesProvider(list.id), (l) => l.isNotEmpty),
      ),
      ['a', 'b'],
    );
  });

  test('an unknown or deleted list has no episodes', () async {
    expect(
      await until(
        smartListEpisodesProvider('3f2504e0-4f89-41d3-9a0c-0305e82c3301'),
        (l) => true,
      ),
      isEmpty,
    );
    final repo = container.read(smartListRepositoryProvider);
    final list = await repo.create(
      name: 'Temp',
      colour: SmartListColour.sand,
      definition: const SmartListDefinition(),
    );
    final p = smartListEpisodesProvider(list.id);
    await until(p, (l) => l.length == 3);
    await repo.delete(list.id);
    expect(await until(p, (l) => l.isEmpty), isEmpty);
  });

  test('smartListCountsProvider has one count per list', () async {
    final repo = container.read(smartListRepositoryProvider);
    final all = await repo.create(
      name: 'All',
      colour: SmartListColour.mist,
      definition: const SmartListDefinition(),
    );
    final two = await repo.create(
      name: 'Two',
      colour: SmartListColour.sky,
      definition: const SmartListDefinition(limit: 2),
    );
    final counts = await until(
      smartListCountsProvider,
      (m) => m[all.id] == 3 && m[two.id] == 2,
    );
    expect(counts, {all.id: 3, two.id: 2});
    await states.markPlayed(feed, 'a');
    await until(
      smartListCountsProvider,
      (m) => m[all.id] == 2 && m[two.id] == 2,
    );
  });

  test(
    'watchAll of the state repository carries archived and played',
    () async {
      await states.archive(feed, 'a');
      await states.savePosition(feed, 'b', const Duration(minutes: 2));
      final map = await states.watchAll().first;
      expect(map[EpisodeRef(feed, 'a')]!.archived, isTrue);
      expect(map[EpisodeRef(feed, 'b')]!.position, const Duration(minutes: 2));
    },
  );
}
