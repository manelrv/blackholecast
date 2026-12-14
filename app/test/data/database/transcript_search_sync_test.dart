import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';

/// T1 of `odd/tasks/transcripts.md` (S4): the transcript lines follow the
/// subscription and the stored episodes.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  const key = 'https://a.example.com/feed';

  late AppDatabase db;
  late DriftPodcastRepository repository;
  late DriftTranscriptIndex index;
  late String body;
  late DateTime now;

  String xml(List<String> guids) =>
      '<?xml version="1.0"?><rss version="2.0"><channel><title>Show</title>'
      '${[for (final g in guids) '<item><title>T $g</title><guid>$g</guid>'
            '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/></item>'].join()}'
      '</channel></rss>';

  Transcript transcript(List<String> texts) => Transcript(
    synced: true,
    segments: [
      for (final (i, t) in texts.indexed)
        TranscriptSegment(
          start: Duration(minutes: i),
          text: t,
        ),
    ],
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 3, 1, 12);
    body = xml([]);
    repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (_) async => http.Response(
            body,
            200,
            headers: {'content-type': 'application/rss+xml'},
          ),
        ),
        userAgent: 'test',
      ),
      clock: () => now,
      credentialStore: FakeCredentialStore(),
    );
    index = DriftTranscriptIndex(db);
  });
  tearDown(() => db.close());

  Future<Map<String, List<(int?, String)>>> rows([String feedUrl = key]) async {
    final found = await db
        .customSelect(
          'SELECT guid, start_ms, text FROM transcript_lines '
          'WHERE feed_url = ? ORDER BY guid, id',
          variables: [Variable.withString(feedUrl)],
        )
        .get();
    final out = <String, List<(int?, String)>>{};
    for (final r in found) {
      (out[r.read<String>('guid')] ??= []).add((
        r.readNullable<int>('start_ms'),
        r.read<String>('text'),
      ));
    }
    return out;
  }

  /// The FTS table holds exactly the text of `transcript_lines` (checked by
  /// SQLite itself: it throws when an external-content index is out of step).
  Future<void> expectFtsInStep() => db.customStatement(
    "INSERT INTO transcript_search (transcript_search, rank) "
    "VALUES ('integrity-check', 1)",
  );

  Future<int> hits(String word) async =>
      (await db
              .customSelect(
                'SELECT rowid FROM transcript_search WHERE transcript_search MATCH ?',
                variables: [Variable.withString(word)],
              )
              .get())
          .length;

  Future<void> refresh() async {
    now = now.add(const Duration(minutes: 1));
    await repository.refresh(feed);
  }

  test('indexes one row per line with its start time, for a subscribed '
      'podcast', () async {
    body = xml(['g1']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['uno', 'dos']));
    // Two short cues a minute apart: two lines.
    expect(await rows(), {
      'g1': [(0, 'uno'), (60000, 'dos')],
    });
    expect(await index.entry(feed, 'g1'), isNotNull);
    expect(await index.entry(feed, 'g2'), isNull);
  });

  test('a static transcript has rows without a time', () async {
    body = xml(['g1']);
    await repository.subscribe(feed);
    await index.replace(
      feed,
      'g1',
      const Transcript(
        synced: false,
        segments: [
          TranscriptSegment(start: Duration.zero, text: 'Primer párrafo'),
          TranscriptSegment(start: Duration.zero, text: 'Segundo'),
        ],
      ),
    );
    expect(await rows(), {
      'g1': [(null, 'Primer párrafo'), (null, 'Segundo')],
    });
  });

  test('replacing writes the new lines and drops the old ones', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['uno', 'dos', 'tres']));
    await index.replace(feed, 'g2', transcript(['otro']));
    await index.replace(feed, 'g1', transcript(['nuevo']));
    expect(await rows(), {
      'g1': [(0, 'nuevo')],
      'g2': [(0, 'otro')],
    });
  });

  test('the text index follows the lines: replaced and removed text is no '
      'longer found, and SQLite agrees the two are in step', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['viejo texto', 'otro']));
    await index.replace(feed, 'g2', transcript(['viejo también']));
    expect(await hits('viejo'), 2);
    await index.replace(feed, 'g1', transcript(['nuevo']));
    expect(await hits('viejo'), 1);
    expect(await hits('nuevo'), 1);
    await expectFtsInStep();
    // g2 left the feed but owns transcript text: a refresh keeps it.
    body = xml(['g1']);
    await refresh();
    expect(await hits('viejo'), 1);
    expect(await hits('nuevo'), 1);
    await expectFtsInStep();
    // Removing the episode row itself prunes the text and the index follows.
    await db.customStatement("DELETE FROM episodes WHERE guid = 'g2'");
    await db.pruneTranscripts(key);
    expect(await hits('viejo'), 0);
    expect(await hits('nuevo'), 1);
    await expectFtsInStep();
  });

  // Download-sourced lines are written only while the download exists.
  Future<void> markDownloaded(List<String> guids) async {
    for (final g in guids) {
      await db.customStatement(
        'INSERT INTO downloads (feed_url, guid, local_path, state, '
        "created_at) VALUES (?, ?, ?, 'completed', 0)",
        [feed.toString(), g, '$g.mp3'],
      );
    }
  }

  test('the entry records the source, the line count and the file stamp; a '
      'file with no lines is recorded with 0', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await markDownloaded(['g1', 'g2']);
    await index.replace(
      feed,
      'g1',
      transcript(['uno', 'dos']),
      source: TranscriptSource.download,
      stamp: 's1',
    );
    final e = (await index.entry(feed, 'g1'))!;
    expect(
      (e.source, e.lineCount, e.stamp),
      (TranscriptSource.download, 2, 's1'),
    );
    await index.replace(
      feed,
      'g2',
      const Transcript(synced: true, segments: []),
      source: TranscriptSource.download,
      stamp: 's2',
    );
    final empty = (await index.entry(feed, 'g2'))!;
    expect(
      (empty.source, empty.lineCount, empty.stamp),
      (TranscriptSource.download, 0, 's2'),
    );
    expect((await rows()).keys, ['g1']);
    // Replacing with a file with no lines drops the old lines.
    await index.replace(
      feed,
      'g1',
      const Transcript(synced: true, segments: []),
    );
    expect(await rows(), isEmpty);
    expect((await index.entry(feed, 'g1'))!.lineCount, 0);
  });

  test('opening marks download rows as opened, nothing else changes', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await markDownloaded(['g1', 'g2']);
    await index.replace(
      feed,
      'g1',
      transcript(['uno']),
      source: TranscriptSource.download,
      stamp: 's',
    );
    await index.replace(feed, 'g2', transcript(['dos']), stamp: 't');
    await index.markOpened(feed, 'g1');
    await index.markOpened(feed, 'g2');
    await index.markOpened(feed, 'unknown');
    expect((await index.entry(feed, 'g1'))!.source, TranscriptSource.opened);
    expect((await index.entry(feed, 'g1'))!.stamp, 's');
    expect((await index.entry(feed, 'g2'))!.source, TranscriptSource.opened);
    expect(await index.entry(feed, 'unknown'), isNull);
    expect((await rows()).keys, ['g1', 'g2']);
  });

  test('a refresh retries what was refused, and keeps the entries of '
      'episodes that are gone', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await index.replace(feed, 'late', transcript(['x']), stamp: 'a');
    await index.replace(
      feed,
      'g1',
      const Transcript(synced: true, segments: []),
    );
    await index.replace(feed, 'g2', transcript(['dos']));
    expect((await index.entry(feed, 'late'))!.source, TranscriptSource.refused);
    body = xml(['g1', 'g2', 'g3']);
    await refresh();
    // The refused one is forgotten (so its file is tried again); an empty
    // file stays recorded; lines stay.
    expect(await index.entry(feed, 'late'), isNull);
    expect((await index.entry(feed, 'g1'))!.lineCount, 0);
    body = xml(['g2']);
    await refresh();
    expect(await index.entry(feed, 'g1'), isNotNull);
    expect((await rows()).keys, ['g2']);
    expect(await index.entry(feed, 'g2'), isNotNull);
    // Only an episode row that no longer exists loses its entry.
    await db.customStatement("DELETE FROM episodes WHERE guid = 'g1'");
    await db.pruneTranscripts(key);
    expect(await index.entry(feed, 'g1'), isNull);
  });

  test('every statement that runs per episode or per refresh is an index '
      'lookup, never a scan of the transcript tables', () async {
    body = xml(['g1']);
    await repository.subscribe(feed);
    // Enough rows for the planner to have something to choose from.
    await db.batch((b) {
      for (var i = 0; i < 300; i++) {
        b.customStatement(
          'INSERT INTO transcript_lines (feed_url, guid, start_ms, text) '
          'VALUES (?, ?, ?, ?)',
          ['https://other.example.com/feed', 'g$i', i, 'texto $i'],
        );
        b.customStatement(
          "INSERT INTO transcript_indexed VALUES (?, ?, 'download', 1, 's')",
          ['https://other.example.com/feed', 'g$i'],
        );
      }
    });
    expect(transcriptHotStatements, isNotEmpty);
    for (final sql in transcriptHotStatements) {
      final plan = await db
          .customSelect(
            'EXPLAIN QUERY PLAN $sql',
            variables: [
              Variable.withString(key),
              if (sql.contains('?2')) Variable.withString('g1'),
            ],
          )
          .get();
      for (final row in plan) {
        final detail = row.read<String>('detail');
        expect(
          detail,
          isNot(matches(RegExp(r'SCAN transcript_(lines|indexed|search)'))),
          reason: '$sql\n$detail',
        );
      }
    }
  });

  test('pruning a feed that has no transcript rows leaves the other feeds '
      'alone', () async {
    body = xml(['g1']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['uno']));
    final other = Uri.parse('https://b.example.com/feed');
    await db.pruneTranscripts('https://nobody.example.com/feed');
    await db.pruneTranscripts(other.toString());
    expect((await rows()).keys, ['g1']);
  });

  test('only a stored episode of a subscribed podcast is indexed', () async {
    body = xml(['g1']);
    await repository.subscribe(feed);
    await index.replace(feed, 'unknown', transcript(['x']));
    await index.replace(
      Uri.parse('https://nobody.example.com/feed'),
      'g1',
      transcript(['x']),
    );
    expect(
      await db.customSelect('SELECT * FROM transcript_lines').get(),
      isEmpty,
    );
    // Recorded as refused (nothing held), so a start-up does not try again.
    expect(
      (await index.entry(feed, 'unknown'))!.source,
      TranscriptSource.refused,
    );
    expect((await index.entry(feed, 'unknown'))!.lineCount, 0);
    await repository.unsubscribe(feed);
    await index.replace(feed, 'g1', transcript(['x']));
    expect(
      await db.customSelect('SELECT * FROM transcript_lines').get(),
      isEmpty,
    );
    expect((await index.entry(feed, 'g1'))!.source, TranscriptSource.refused);
  });

  test('a failed insert leaves the old lines (one transaction)', () async {
    body = xml(['g1']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['viejo']));
    await expectLater(
      db.replaceTranscriptLines(key, 'g1', [
        const TranscriptLine(Duration.zero, 'nuevo'),
        // Fails while the rows are being written, after the old ones went.
        _ThrowingLine(),
      ]),
      throwsA(anything),
    );
    expect(await rows(), {
      'g1': [(0, 'viejo')],
    });
  });

  test('a refresh that drops an episode keeps its lines; a missing episode row '
      'drops them', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['uno']));
    await index.replace(feed, 'g2', transcript(['dos']));
    body = xml(['g2', 'g3']);
    await refresh();
    expect((await rows()).keys, ['g1', 'g2']);
    await db.customStatement("DELETE FROM episodes WHERE guid = 'g1'");
    await db.pruneTranscripts(key);
    expect((await rows()).keys, ['g2']);
  });

  test('an episode the feed dropped but the app keeps (started) keeps its '
      'lines', () async {
    body = xml(['g1', 'g2']);
    await repository.subscribe(feed);
    await index.replace(feed, 'g1', transcript(['uno']));
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: key,
            guid: 'g1',
            positionMs: const Value(5000),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );
    body = xml(['g3']);
    await refresh();
    expect((await rows()).keys, ['g1']);
  });

  test(
    'unsubscribing removes every line of that podcast and no other',
    () async {
      final other = Uri.parse('https://b.example.com/feed');
      body = xml(['g1']);
      await repository.subscribe(feed);
      await repository.subscribe(other);
      await index.replace(feed, 'g1', transcript(['uno']));
      await index.replace(other, 'g1', transcript(['otro']));
      await repository.unsubscribe(feed);
      expect(await rows(), isEmpty);
      expect(await index.entry(feed, 'g1'), isNull);
      expect((await rows('https://b.example.com/feed')).keys, ['g1']);
      expect(await index.entry(other, 'g1'), isNotNull);
      await expectFtsInStep();
    },
  );
}

class _ThrowingLine implements TranscriptLine {
  @override
  Duration? get start => null;

  @override
  String get text => throw StateError('boom');
}
