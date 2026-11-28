import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_search_service.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_search_repository.dart';

/// T1 of `odd/tasks/transcripts.md` (S3): the "In transcripts" group.
void main() {
  late AppDatabase db;
  late DriftPodcastRepository podcasts;
  late DriftTranscriptIndex index;
  late DriftSearchService service;
  final feeds = <String, String>{};

  String rfc(DateTime d) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    String two(int n) => n.toString().padLeft(2, '0');
    return '${days[d.weekday - 1]}, ${two(d.day)} ${months[d.month - 1]} '
        '${d.year} ${two(d.hour)}:${two(d.minute)}:00 +0000';
  }

  Future<Uri> seed(
    String host,
    List<(String guid, String title, DateTime? date)> episodes,
  ) async {
    final url = 'https://$host/feed';
    feeds[url] =
        '<?xml version="1.0"?><rss version="2.0"><channel><title>$host</title>'
        '${[for (final (g, t, d) in episodes) '<item><title>$t</title><guid>$g</guid>'
              '${d == null ? '' : '<pubDate>${rfc(d)}</pubDate>'}'
              '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/></item>'].join()}'
        '</channel></rss>';
    await podcasts.subscribe(Uri.parse(url));
    return Uri.parse(url);
  }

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
    feeds.clear();
    db = AppDatabase(NativeDatabase.memory());
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (r) async => http.Response(
            feeds[r.url.toString()] ?? '',
            feeds.containsKey(r.url.toString()) ? 200 : 404,
            headers: {'content-type': 'application/rss+xml; charset=utf-8'},
          ),
        ),
        userAgent: 'test',
      ),
      credentialStore: FakeCredentialStore(),
    );
    index = DriftTranscriptIndex(db);
    service = DriftSearchService(db, FakeSearchRepository());
  });
  tearDown(() => db.close());

  Future<SearchResults> local(String q, {int? limit = 5}) =>
      service.search(q, limitPerGroup: limit, includeDirectory: false).last;

  List<String> guids(SearchResults r) => [
    for (final h in r.transcripts.items) h.episode.guid,
  ];

  test('accents and case are ignored, both ways', () async {
    final feed = await seed('a.test', [('g1', 'Uno', null)]);
    await index.replace(feed, 'g1', timed([(5, 'Hablamos de la CANCIÓN')]));
    for (final q in ['cancion', 'CANCIÓN', 'canción', 'cancio']) {
      expect(guids(await local(q)), ['g1'], reason: q);
    }
    expect(guids(await local('zzz')), isEmpty);
  });

  test(
    'a hit carries the podcast, the episode, the line and its time',
    () async {
      final feed = await seed('a.test', [('g1', 'Uno', null)]);
      await index.replace(
        feed,
        'g1',
        Transcript(
          synced: true,
          segments: [
            const TranscriptSegment(start: Duration.zero, text: 'Intro música'),
            const TranscriptSegment(
              start: Duration(minutes: 12, seconds: 34),
              text: 'Y aquí hablamos del cambio climático',
              speaker: 'Ana',
            ),
          ],
        ),
      );
      final hit = (await local('climatico')).transcripts.items.single;
      expect(hit.podcast.title, 'a.test');
      expect(hit.episode.title, 'Uno');
      expect(hit.start, const Duration(minutes: 12, seconds: 34));
      expect(hit.snippet, 'Y aquí hablamos del cambio climático');
    },
  );

  test('the snippet is plain text trimmed around the match', () async {
    final feed = await seed('a.test', [('g1', 'Uno', null)]);
    final long = '${'relleno ' * 30}la canción del verano ${'final ' * 30}';
    await index.replace(feed, 'g1', timed([(3, long)]));
    final hit = (await local('cancion')).transcripts.items.single;
    expect(hit.snippet.length, lessThanOrEqualTo(124));
    expect(hit.snippet, contains('canción'));
    expect(hit.snippet, startsWith('…'));
  });

  test('one hit per episode: the best matching line', () async {
    final feed = await seed('a.test', [('g1', 'Uno', null)]);
    await index.replace(
      feed,
      'g1',
      timed([
        (10, 'Una vez el cambio y luego muchas otras palabras sin relación'),
        (700, 'cambio cambio'),
        (900, 'otra cosa'),
      ]),
    );
    final r = await local('cambio');
    expect(r.transcripts.items, hasLength(1));
    expect(r.transcripts.total, 1);
    expect(r.transcripts.items.single.start, const Duration(seconds: 700));
  });

  test('a static transcript hit has no time', () async {
    final feed = await seed('a.test', [('g1', 'Uno', null)]);
    await index.replace(
      feed,
      'g1',
      const Transcript(
        synced: false,
        segments: [
          TranscriptSegment(start: Duration.zero, text: 'Texto sobre lluvia'),
        ],
      ),
    );
    final hit = (await local('lluvia')).transcripts.items.single;
    expect(hit.start, isNull);
    expect(hit.snippet, 'Texto sobre lluvia');
  });

  test(
    'every word must match, the last one as a prefix; operators are text',
    () async {
      final feed = await seed('a.test', [('g1', 'Uno', null)]);
      await index.replace(feed, 'g1', timed([(1, 'el cambio climático ya')]));
      expect(guids(await local('cambio clim')), ['g1']);
      expect(guids(await local('cambio lluvia')), isEmpty);
      for (final q in ['"', 'cambio OR', 'NOT cambio', 'title:cambio', '* (']) {
        await local(q); // must not throw
      }
    },
  );

  test('ranking: relevance, then started, then newer', () async {
    final feed = await seed('a.test', [
      ('old', 'Old', DateTime.utc(2026, 1, 1)),
      ('new', 'New', DateTime.utc(2026, 2, 1)),
      ('started', 'Started', DateTime.utc(2025, 1, 1)),
      ('strong', 'Strong', DateTime.utc(2024, 1, 1)),
    ]);
    for (final g in ['old', 'new', 'started']) {
      await index.replace(feed, g, timed([(1, 'hablamos del eclipse hoy')]));
    }
    await index.replace(feed, 'strong', timed([(1, 'eclipse eclipse')]));
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feed.toString(),
            guid: 'started',
            positionMs: const Value(5000),
            updatedAt: DateTime.utc(2026, 3, 1),
            deviceId: 'dev',
          ),
        );
    expect(guids(await local('eclipse')), ['strong', 'started', 'new', 'old']);
  });

  test('limits: the group is cut, the total is the real count, null gives '
      'everything', () async {
    final feed = await seed('a.test', [
      for (var i = 0; i < 8; i++)
        ('g$i', 'Ep $i', DateTime.utc(2026, 1, 1 + i)),
    ]);
    for (var i = 0; i < 8; i++) {
      await index.replace(feed, 'g$i', timed([(1, 'tema del volcán')]));
    }
    final cut = (await local('volcan', limit: 3)).transcripts;
    expect(cut.items, hasLength(3));
    expect(cut.total, 8);
    expect(cut.hasMore, isTrue);
    expect(
      (await local('volcan', limit: null)).transcripts.items,
      hasLength(8),
    );
  });

  test('the Episodes group is separate: a transcript-only match is not an '
      'episode hit, and a title match is not a transcript hit', () async {
    final feed = await seed('a.test', [
      ('t', 'Volcanes', null),
      ('x', 'Otro', null),
    ]);
    await index.replace(feed, 'x', timed([(1, 'hablamos de volcanes')]));
    final r = await local('volcanes');
    expect([for (final h in r.episodes.items) h.episode.guid], ['t']);
    expect(guids(r), ['x']);
  });

  test('an episode in both groups appears in both', () async {
    final feed = await seed('a.test', [('t', 'Volcanes', null)]);
    await index.replace(feed, 't', timed([(9, 'volcanes por todas partes')]));
    final r = await local('volcanes');
    expect(r.episodes.items.single.episode.guid, 't');
    expect(r.transcripts.items.single.episode.guid, 't');
  });

  test('an unsubscribed podcast has no transcript hits', () async {
    final feed = await seed('a.test', [('g1', 'Uno', null)]);
    await index.replace(feed, 'g1', timed([(1, 'volcán')]));
    await podcasts.unsubscribe(feed);
    expect(guids(await local('volcan')), isEmpty);
  });

  test(
    'links, empty text and text without words leave the group empty',
    () async {
      final feed = await seed('a.test', [('g1', 'Uno', null)]);
      await index.replace(feed, 'g1', timed([(1, 'volcán')]));
      expect((await local('https://x.test/feed')).transcripts.items, isEmpty);
      expect((await local('')).transcripts.items, isEmpty);
      expect((await local('  !! ')).transcripts.items, isEmpty);
    },
  );
}
