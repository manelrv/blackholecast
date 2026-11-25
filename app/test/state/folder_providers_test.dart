import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_folder_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final now = DateTime.utc(2026, 11, 25, 12);
  Episode ep(String guid, {int daysAgo = 1}) => Episode(
    guid: guid,
    title: 'Episode $guid',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
    publishedAt: now.subtract(Duration(days: daysAgo)),
  );
  Podcast show(String name, List<Episode> episodes) => Podcast(
    feedUrl: Uri.parse('https://$name.example/feed.xml'),
    title: name.toUpperCase(),
    episodes: episodes,
  );

  final a = show('a', [ep('a1', daysAgo: 3), ep('a2', daysAgo: 1)]);
  final b = show('b', [ep('b1')]);
  final c = show('c', [ep('c1')]);
  // One episode exactly 7 days old counts as new, 8 days old does not.
  final d = show('d', [ep('d8', daysAgo: 8), ep('d7', daysAgo: 7)]);

  late AppDatabase db;
  late FakeEpisodeStateRepository states;
  late FakeQueueRepository queue;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    states = FakeEpisodeStateRepository();
    queue = FakeQueueRepository();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        podcastRepositoryProvider.overrideWithValue(
          FakePodcastRepository([a, b, c, d]),
        ),
        episodeStateRepositoryProvider.overrideWithValue(states),
        queueRepositoryProvider.overrideWithValue(queue),
        episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
        smartListClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  Future<T> until<T>(ProviderListenable<T> p, bool Function(T) test) async {
    final sub = container.listen(p, (_, _) {});
    addTearDown(sub.close);
    for (var i = 0; i < 200; i++) {
      final v = container.read(p);
      if (test(v)) return v;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw TestFailure('no matching value, last: ${container.read(p)}');
  }

  FolderRepository repo() => container.read(folderRepositoryProvider);

  Future<Folder> folder(String name) => repo().create(
    name: name,
    colour: SmartListColour.sky,
    icon: FolderIcon.folder,
  );

  List<String> titles(List<Podcast> l) => [for (final p in l) p.title];

  test('the repository provider is the drift repository', () {
    expect(
      container.read(folderRepositoryProvider),
      isA<DriftFolderRepository>(),
    );
  });

  test('the layout: folders in order, then the loose podcasts', () async {
    final one = await folder('One');
    final two = await folder('Two');
    await repo().setFolder(b.feedUrl, two.id);
    await repo().setFolder(c.feedUrl, two.id);
    final layout = await until(
      libraryLayoutProvider,
      (l) => l.folders.length == 2 && l.loose.length == 2,
    );
    expect([for (final f in layout.folders) f.folder.id], [one.id, two.id]);
    expect(titles(layout.folders[0].podcasts), isEmpty);
    expect(titles(layout.folders[1].podcasts), ['B', 'C']);
    expect(titles(layout.loose), ['A', 'D']);
  });

  test('a deleted folder releases its podcasts into the loose ones', () async {
    final one = await folder('One');
    await repo().setFolder(a.feedUrl, one.id);
    await until(libraryLayoutProvider, (l) => l.loose.length == 3);
    await repo().delete(one.id);
    final layout = await until(
      libraryLayoutProvider,
      (l) => l.folders.isEmpty && l.loose.length == 4,
    );
    expect(titles(layout.loose), ['A', 'B', 'C', 'D']);
  });

  test('with no folders every podcast is loose', () async {
    final layout = await until(
      libraryLayoutProvider,
      (l) => l.loose.isNotEmpty,
    );
    expect(layout.folders, isEmpty);
    expect(titles(layout.loose), ['A', 'B', 'C', 'D']);
  });

  test('a list with a folder filter follows the folder membership', () async {
    final one = await folder('One');
    final list = await container
        .read(smartListRepositoryProvider)
        .create(
          name: 'In one',
          colour: SmartListColour.sky,
          definition: SmartListDefinition(folders: [one.id]),
        );
    final p = smartListEpisodesProvider(list.id);
    var got = await until(p, (v) => v.hasValue);
    expect(got.value, isEmpty);
    await repo().setFolder(a.feedUrl, one.id);
    got = await until(p, (v) => (v.value ?? const []).isNotEmpty);
    expect([for (final e in got.value!) e.episode.guid], ['a2', 'a1']);
    await repo().setFolder(a.feedUrl, null);
    got = await until(p, (v) => (v.value ?? const []).isEmpty);
    expect(got.value, isEmpty);
  });

  test('the editor preview counts the folder podcasts', () async {
    final one = await folder('One');
    await repo().setFolder(b.feedUrl, one.id);
    final p = smartListPreviewProvider(SmartListDefinition(folders: [one.id]));
    final got = await until(p, (v) => v.value == 1);
    expect(got.value, 1);
  });

  group('play new', () {
    Future<int> playNew(String id) => container.read(folderPlayNewProvider)(id);

    Future<Folder> filled() async {
      final f = await folder('One');
      await repo().setFolder(a.feedUrl, f.id);
      await repo().setFolder(b.feedUrl, f.id);
      await until(
        libraryLayoutProvider,
        (l) => l.folders.isNotEmpty && l.folders.first.podcasts.length == 2,
      );
      return f;
    }

    List<String> queued() => [for (final e in queue.current) e.episode.guid];

    test(
      'queues the unplayed episodes last, newest first per podcast',
      () async {
        final f = await filled();
        await queue.addLast(c, c.episodes.first);
        expect(await playNew(f.id), 3);
        expect(queued(), ['c1', 'a2', 'a1', 'b1']);
      },
    );

    test('leaves out played and already queued episodes', () async {
      final f = await filled();
      await states.markPlayed(a.feedUrl, 'a1');
      await queue.addLast(b, b.episodes.first);
      expect(await playNew(f.id), 1);
      expect(queued(), ['b1', 'a2']);
      expect(await playNew(f.id), 0);
      expect(queued(), ['b1', 'a2']);
    });

    test('queues only what the card counts as new (7 days)', () async {
      final f = await filled();
      await repo().setFolder(d.feedUrl, f.id);
      await until(
        libraryLayoutProvider,
        (l) => l.folders.first.podcasts.length == 3,
      );
      expect(await playNew(f.id), 4);
      expect(queued(), ['a2', 'a1', 'b1', 'd7']);
    });

    test('an unknown folder queues nothing', () async {
      await filled();
      expect(await playNew('3f2504e0-4f89-41d3-9a0c-0305e82c3301'), 0);
      expect(queued(), isEmpty);
    });
  });
}
