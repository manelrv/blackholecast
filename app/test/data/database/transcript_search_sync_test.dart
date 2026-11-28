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
          'SELECT guid, start_ms, text FROM transcript_search '
          'WHERE feed_url = ? ORDER BY guid, rowid',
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
    expect(await index.has(feed, 'g1'), isTrue);
    expect(await index.has(feed, 'g2'), isFalse);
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
      await db.customSelect('SELECT * FROM transcript_search').get(),
      isEmpty,
    );
    await repository.unsubscribe(feed);
    await index.replace(feed, 'g1', transcript(['x']));
    expect(
      await db.customSelect('SELECT * FROM transcript_search').get(),
      isEmpty,
    );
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

  test(
    'a refresh that drops an episode drops its lines, the others stay',
    () async {
      body = xml(['g1', 'g2']);
      await repository.subscribe(feed);
      await index.replace(feed, 'g1', transcript(['uno']));
      await index.replace(feed, 'g2', transcript(['dos']));
      body = xml(['g2', 'g3']);
      await refresh();
      expect((await rows()).keys, ['g2']);
    },
  );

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
      expect((await rows('https://b.example.com/feed')).keys, ['g1']);
    },
  );
}

class _ThrowingLine implements TranscriptLine {
  @override
  Duration? get start => null;

  @override
  String get text => throw StateError('boom');
}
