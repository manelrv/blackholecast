import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_folder_repository.dart';
import 'package:blackholecast/data/database/drift_smart_list_repository.dart';
import 'package:blackholecast/data/database/smart_list_automation_data.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

final _feedA = Uri.parse('https://a.example.com/feed');
final _feedB = Uri.parse('https://b.example.com/feed');
final _now = DateTime.utc(2026, 11, 25, 12);

NewEpisode _new(Uri feed, String guid) => NewEpisode(
  feedUrl: feed,
  podcastTitle: 'P',
  episode: Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  ),
);

/// What the background worker reads from the shared database to fold smart
/// lists into the notification.
void main() {
  late AppDatabase db;
  late DriftSmartListRepository lists;

  Future<void> store(Uri feed, String guid, {bool removed = false}) async {
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feed.toString(),
            title: 'P ${feed.host}',
            type: 'episodic',
            addedAt: _now,
            removed: Value(removed),
            updatedAt: _now,
            deviceId: 'dev',
          ),
          mode: InsertMode.insertOrIgnore,
        );
    await db
        .into(db.episodes)
        .insert(
          EpisodesCompanion.insert(
            feedUrl: feed.toString(),
            guid: guid,
            feedIndex: 0,
            title: 'Episode $guid',
            enclosureUrl: 'https://cdn.example.com/$guid.mp3',
            type: 'full',
            publishedAt: Value(_now.subtract(const Duration(hours: 1))),
          ),
        );
  }

  Future<void> list(String name, SmartListDefinition d) =>
      lists.create(name: name, colour: SmartListColour.sky, definition: d);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    lists = DriftSmartListRepository(db, clock: () => _now);
  });
  tearDown(() => db.close());

  test('counts the new episodes in each list that notifies, from the '
      'stored lists', () async {
    await store(_feedA, 'a1');
    await store(_feedA, 'a2');
    await store(_feedB, 'b1');
    await list('Everything', const SmartListDefinition(notifyNew: true));
    await list(
      'Only B',
      SmartListDefinition(podcasts: [_feedB.toString()], notifyNew: true),
    );
    await list('Silent', const SmartListDefinition());
    final counts = await smartListNewCountsFromDatabase(db, [
      _new(_feedA, 'a2'),
      _new(_feedB, 'b1'),
    ], _now);
    expect(
      [for (final c in counts) (c.name, c.count)],
      [('Everything', 2), ('Only B', 1)],
    );
  });

  test('no lists, a played episode and an unsubscribed podcast count '
      'nothing', () async {
    await store(_feedA, 'a1');
    expect(
      await smartListNewCountsFromDatabase(db, [_new(_feedA, 'a1')], _now),
      isEmpty,
    );
    await list('Everything', const SmartListDefinition(notifyNew: true));
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: _feedA.toString(),
            guid: 'a1',
            played: const Value(true),
            updatedAt: _now,
            deviceId: 'dev',
          ),
        );
    expect(
      await smartListNewCountsFromDatabase(db, [_new(_feedA, 'a1')], _now),
      isEmpty,
    );
    await store(_feedB, 'b1', removed: true);
    expect(
      await smartListNewCountsFromDatabase(db, [_new(_feedB, 'b1')], _now),
      isEmpty,
    );
  });

  test('a list with a folder filter counts the podcasts in that folder, '
      'not those in a deleted one', () async {
    await store(_feedA, 'a1');
    await store(_feedB, 'b1');
    final folders = DriftFolderRepository(db, clock: () => _now);
    final kept = await folders.create(
      name: 'Kept',
      colour: SmartListColour.sky,
      icon: FolderIcon.news,
    );
    final gone = await folders.create(
      name: 'Gone',
      colour: SmartListColour.sky,
      icon: FolderIcon.news,
    );
    await folders.setFolder(_feedA, kept.id);
    await folders.setFolder(_feedB, gone.id);
    await list(
      'Folders',
      SmartListDefinition(folders: [kept.id, gone.id], notifyNew: true),
    );
    final recent = [_new(_feedA, 'a1'), _new(_feedB, 'b1')];
    expect(
      [
        for (final c in await smartListNewCountsFromDatabase(db, recent, _now))
          (c.name, c.count),
      ],
      [('Folders', 2)],
    );
    await folders.delete(gone.id);
    expect(
      [
        for (final c in await smartListNewCountsFromDatabase(db, recent, _now))
          (c.name, c.count),
      ],
      [('Folders', 1)],
    );
  });
}
