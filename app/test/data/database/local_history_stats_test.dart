import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_history_repository.dart';
import 'package:blackholecast/data/database/drift_listening_stats_repository.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/local_file_rows.dart';

/// S7 and S4 of `odd/tasks/i42-local-audio.md`: the plays of a file of My
/// files are in this device's history and statistics, nothing is written for
/// a file that is gone, and nothing is queued for sync.
void main() {
  late AppDatabase db;
  late DriftHistoryRepository history;
  late DriftListeningStatsRepository stats;
  late LocalFile file;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final now = DateTime.utc(2026, 5, 1, 8);
    history = DriftHistoryRepository(db, clock: () => now);
    stats = DriftListeningStatsRepository(db, clock: () => now);
    file = await insertLocalFile(
      db,
      'aaaa',
      title: 'Lecture',
      album: 'Course',
      duration: const Duration(minutes: 40),
    );
  });
  tearDown(() => db.close());

  Future<int> historyRows() async =>
      (await db.select(db.listeningHistory).get()).length;

  test('a play of a stored file is in the history, from its snapshot, and '
      'queues nothing', () async {
    await history.record(file.podcast, file.episode);
    final entry = (await history.watch().first).single;
    expect(entry.feedUrl, localFilesFeedUrl);
    expect(entry.guid, 'aaaa');
    expect(entry.episodeTitle, 'Lecture');
    expect(entry.podcastTitle, 'Course');
    expect(entry.podcast.feedUrl, localFilesFeedUrl);
    expect(entry.episode.guid, 'aaaa');
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('a late write for a deleted file brings no row back', () async {
    await db.delete(db.localFiles).go();
    await history.record(file.podcast, file.episode);
    expect(await historyRows(), 0);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('a normal episode is recorded and queued as before, even with no '
      'file stored', () async {
    await db.delete(db.localFiles).go();
    final podcast = Podcast(
      feedUrl: Uri.parse('https://a.example.com/feed'),
      title: 'Alpha',
    );
    await history.record(
      podcast,
      Episode(
        guid: 'g1',
        title: 'One',
        enclosure: Enclosure(url: Uri.parse('https://a.example.com/g1.mp3')),
      ),
    );
    expect(await historyRows(), 1);
    expect(await db.select(db.syncOutbox).get(), hasLength(1));
  });

  test('listening time on files adds to the device statistics, and queues '
      'nothing', () async {
    await stats.add([
      StatsIncrement(
        day: '2026-05-01',
        feedUrl: localFilesFeedUrl,
        listened: const Duration(minutes: 5),
      ),
    ]);
    final s = await stats.watch(StatsRange.all).first;
    expect(s.total.listened, const Duration(minutes: 5));
    expect(s.podcasts.single.feedUrl, localFilesFeedUrl);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });
}
