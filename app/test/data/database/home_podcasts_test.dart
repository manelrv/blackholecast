import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/continue_listening.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/new_episode.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// T2b of odd/tasks/build-23.md: the stream Home reads (podcasts with only the
/// episodes it can show) gives what Home computes from the full subscriptions.
void main() {
  final now = DateTime.utc(2026, 12, 30, 12);
  late AppDatabase db;
  late DriftPodcastRepository repo;

  String pub(Duration ago) {
    final t = now.subtract(ago);
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    String two(int n) => n.toString().padLeft(2, '0');
    return '${days[t.weekday - 1]}, ${two(t.day)} ${months[t.month - 1]} '
        '${t.year} ${two(t.hour)}:${two(t.minute)}:00 GMT';
  }

  String item(String guid, Duration? ago) =>
      '<item><title>$guid</title><guid>$guid</guid>'
      '${ago == null ? '' : '<pubDate>${pub(ago)}</pubDate>'}'
      '<enclosure url="https://cdn.example.com/$guid.mp3" type="audio/mpeg"/>'
      '</item>';

  String feed(String title, List<String> items) =>
      '<?xml version="1.0"?><rss version="2.0"><channel><title>$title</title>'
      '${items.join()}</channel></rss>';

  final feeds = <String, String>{};

  Uri uri(String name) => Uri.parse('https://$name.example.com/feed');

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    feeds.clear();
    feeds['https://a.example.com/feed'] = feed('Alpha', [
      item('a-new', const Duration(days: 2)),
      item('a-old-started', const Duration(days: 30)),
      item('a-old', const Duration(days: 40)),
      item('a-played', const Duration(days: 1)),
      item('a-nodate', null),
    ]);
    feeds['https://b.example.com/feed'] = feed('Bravo', [
      item('b-new1', const Duration(days: 1)),
      item('b-new2', const Duration(days: 3)),
      item('b-edge', const Duration(days: 7, hours: 1)),
      item('b-loaded', const Duration(days: 2)),
      item('b-archived', const Duration(days: 2)),
    ]);
    feeds['https://c.example.com/feed'] = feed('Charlie', [
      item('c-old', const Duration(days: 90)),
    ]);
    final client = MockClient((request) async {
      final body = feeds[request.url.toString()];
      return body == null
          ? http.Response('', 404)
          : http.Response(
              body,
              200,
              headers: {'content-type': 'application/rss+xml; charset=utf-8'},
            );
    });
    repo = DriftPodcastRepository(
      db,
      FeedFetcher(client: client, userAgent: 'test'),
      clock: () => now,
    );
    for (final n in ['a', 'b', 'c']) {
      await repo.subscribe(uri(n));
    }
    await (db.update(db.episodes)..where((e) => e.guid.equals('b-loaded')))
        .write(EpisodesCompanion(firstSeenAt: Value(loadedBackSeenAt)));
    Future<void> state(
      String feedKey,
      String guid, {
      int positionMs = 0,
      bool played = false,
    }) => db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feedKey,
            guid: guid,
            positionMs: Value(positionMs),
            played: Value(played),
            updatedAt: now,
            deviceId: 'd',
          ),
        );
    await state(
      'https://a.example.com/feed',
      'a-old-started',
      positionMs: 5000,
    );
    await state('https://a.example.com/feed', 'a-played', played: true);
    await state('https://b.example.com/feed', 'b-new2', positionMs: 1);
    await db
        .into(db.episodeArchive)
        .insert(
          EpisodeArchiveCompanion.insert(
            feedUrl: 'https://b.example.com/feed',
            guid: 'b-archived',
            archived: const Value(true),
            updatedAt: now,
            deviceId: 'd',
          ),
        );
  });
  tearDown(() => db.close());

  final states = <EpisodeRef, EpisodeState>{
    EpisodeRef(Uri.parse('https://a.example.com/feed'), 'a-old-started'):
        const EpisodeState(position: Duration(seconds: 5)),
    EpisodeRef(Uri.parse('https://a.example.com/feed'), 'a-played'):
        const EpisodeState(played: true),
    EpisodeRef(Uri.parse('https://b.example.com/feed'), 'b-new2'):
        const EpisodeState(position: Duration(milliseconds: 1)),
    EpisodeRef(Uri.parse('https://b.example.com/feed'), 'b-archived'):
        const EpisodeState(archived: true),
  };
  final started = [
    StartedEpisode(
      EpisodeRef(Uri.parse('https://b.example.com/feed'), 'b-new2'),
      const Duration(milliseconds: 1),
    ),
    StartedEpisode(
      EpisodeRef(Uri.parse('https://a.example.com/feed'), 'a-old-started'),
      const Duration(seconds: 5),
    ),
  ];

  List<String> newKeys(List<Podcast> podcasts) => [
    for (final i in newEpisodes(podcasts, states, now))
      '${i.podcast.feedUrl}|${i.episode.guid}',
  ];

  test('the new episodes, their groups, the continue-listening items and the '
      'subscription count equal what the full stream gives', () async {
    final full = await repo.watchSubscriptions().first;
    final home = await repo.watchHomePodcasts().first;

    expect(home.length, full.length);
    expect(
      [for (final p in home) p.feedUrl],
      [for (final p in full) p.feedUrl],
    );
    expect([for (final p in home) p.title], [for (final p in full) p.title]);
    expect(newKeys(home), newKeys(full));
    expect(newKeys(full), [
      'https://b.example.com/feed|b-new1',
      'https://a.example.com/feed|a-new',
    ]);
    expect(
      [
        for (final g in groupNewEpisodes(newEpisodes(home, states, now)))
          [g.podcast.feedUrl, ...g.episodes.map((e) => e.guid)],
      ],
      [
        for (final g in groupNewEpisodes(newEpisodes(full, states, now)))
          [g.podcast.feedUrl, ...g.episodes.map((e) => e.guid)],
      ],
    );
    List<String> cont(List<Podcast> p) => [
      for (final c in continueListening(started, p))
        '${c.podcast.feedUrl}|${c.episode.guid}|${c.position}',
    ];
    expect(cont(home), cont(full));
    expect(cont(full), hasLength(2));
  });

  test('a podcast carries only the episodes of the window and the started '
      'ones', () async {
    final home = await repo.watchHomePodcasts().first;
    List<String> guids(String title) => [
      for (final e in home.firstWhere((p) => p.title == title).episodes) e.guid,
    ];
    // In feed order; the old, unstarted and dateless ones are not read. The
    // window has a day of margin, so b-edge (7 days and an hour) comes too and
    // the consumers' exact rule drops it.
    expect(guids('Alpha'), ['a-new', 'a-old-started', 'a-played']);
    expect(guids('Bravo'), [
      'b-new1',
      'b-new2',
      'b-edge',
      'b-loaded',
      'b-archived',
    ]);
    expect(guids('Charlie'), isEmpty);
  });

  test('a refresh that brings a new episode, and a newly started old '
      'episode, reach the stream', () async {
    final emissions = <List<Podcast>>[];
    final sub = repo.watchHomePodcasts().listen(emissions.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    expect(emissions, hasLength(1));

    feeds['https://c.example.com/feed'] = feed('Charlie', [
      item('c-fresh', const Duration(hours: 1)),
      item('c-old', const Duration(days: 90)),
    ]);
    await repo.refresh(uri('c'));
    await pumpEventQueue();
    expect(
      newKeys(emissions.last),
      contains('https://c.example.com/feed|c-fresh'),
    );

    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: 'https://c.example.com/feed',
            guid: 'c-old',
            positionMs: const Value(3000),
            updatedAt: now,
            deviceId: 'd',
          ),
        );
    await pumpEventQueue();
    expect(
      emissions.last
          .firstWhere((p) => p.title == 'Charlie')
          .episodes
          .map((e) => e.guid),
      contains('c-old'),
    );
  });

  test('a position save of an episode the stream already carries emits '
      'nothing', () async {
    final emissions = <List<Podcast>>[];
    final sub = repo.watchHomePodcasts().listen(emissions.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    final before = emissions.length;
    await (db.update(db.episodeStates)
          ..where((s) => s.guid.equals('a-old-started')))
        .write(const EpisodeStatesCompanion(positionMs: Value(9000)));
    await pumpEventQueue();
    expect(emissions.length, before);
  });

  test('the full stream and every other consumer are unchanged', () async {
    final full = await repo.watchSubscriptions().first;
    expect(full.firstWhere((p) => p.title == 'Alpha').episodes, hasLength(5));
    expect(full.firstWhere((p) => p.title == 'Charlie').episodes, hasLength(1));
  });
}
