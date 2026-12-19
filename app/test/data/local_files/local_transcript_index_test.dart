import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_search_service.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_search_repository.dart';
import '../../support/local_file_rows.dart';

/// S13 of `odd/tasks/i42-local-audio.md`: the transcript of a file of My files
/// is indexed for the search, and only while the file is stored.
void main() {
  late AppDatabase db;
  late DriftTranscriptIndex index;
  late DriftSearchService search;

  Transcript timed(List<(int seconds, String text)> cues) => Transcript(
    synced: true,
    segments: [
      for (final (s, t) in cues)
        TranscriptSegment(
          start: Duration(seconds: s),
          text: t,
        ),
    ],
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    index = DriftTranscriptIndex(db);
    search = DriftSearchService(
      db,
      FakeSearchRepository(),
      localFilesDirectory: () async => Directory(fakeLocalFilesDirectory),
    );
  });
  tearDown(() => db.close());

  Future<int> lines(Uri feed, String guid) async =>
      (await db.select(db.transcriptLines).get())
          .where((l) => l.feedUrl == feed.toString() && l.guid == guid)
          .length;

  test(
    'the lines of a stored file are indexed, as a generated transcript',
    () async {
      await insertLocalFile(db, 'aaaa');
      await index.replace(
        localFilesFeedUrl,
        'aaaa',
        timed([(5, 'Photosynthesis in plants'), (9, 'Light and water')]),
        source: TranscriptSource.generated,
        stamp: 's1',
      );
      expect(await lines(localFilesFeedUrl, 'aaaa'), 1);
      final entry = await index.entry(localFilesFeedUrl, 'aaaa');
      expect(entry?.source, TranscriptSource.generated);
      expect(entry?.lineCount, 1);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    },
  );

  test('nothing is written for a file that is not stored', () async {
    await index.replace(localFilesFeedUrl, 'gone', timed([(1, 'Hello there')]));
    expect(await lines(localFilesFeedUrl, 'gone'), 0);
    expect(await index.entry(localFilesFeedUrl, 'gone'), isNull);
  });

  test('a normal episode of a subscribed podcast is indexed as before, and '
      'one that is not stored is refused', () async {
    final feed = Uri.parse('https://a.example.com/feed');
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feed.toString(),
            title: 'P',
            type: 'episodic',
            addedAt: DateTime.utc(2026),
            removed: const Value(false),
            updatedAt: DateTime.utc(2026),
            deviceId: 'dev',
          ),
        );
    await db
        .into(db.episodes)
        .insert(
          EpisodesCompanion.insert(
            feedUrl: feed.toString(),
            guid: 'g1',
            feedIndex: 0,
            title: 'One',
            enclosureUrl: 'https://cdn.example.com/g1.mp3',
            type: 'full',
          ),
        );
    await index.replace(feed, 'g1', timed([(1, 'Hello there')]));
    await index.replace(feed, 'nope', timed([(1, 'Hello there')]));
    expect(await lines(feed, 'g1'), 1);
    expect(await lines(feed, 'nope'), 0);
    expect((await index.entry(feed, 'nope'))?.source, TranscriptSource.refused);
  });

  test('the search finds the file by what it says, with the line and its '
      'time, and not once the file is gone', () async {
    await insertLocalFile(db, 'aaaa', title: 'Biology class', album: 'Course');
    await index.replace(
      localFilesFeedUrl,
      'aaaa',
      timed([(5, 'Photosynthesis in plants')]),
    );
    final results = await search
        .search('photosynthesis', includeDirectory: false)
        .last;
    final hit = results.transcripts.items.single;
    expect(hit.podcast.feedUrl, localFilesFeedUrl);
    expect(hit.episode.guid, 'aaaa');
    expect(hit.episode.title, 'Biology class');
    expect(hit.start, const Duration(seconds: 5));
    expect(hit.snippet, contains('Photosynthesis'));

    await db.delete(db.localFiles).go();
    final after = await search
        .search('photosynthesis', includeDirectory: false)
        .last;
    expect(after.transcripts.items, isEmpty);
  });
}
