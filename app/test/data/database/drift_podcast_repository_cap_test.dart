import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/big_feed.dart';

void main() {
  final feed = Uri.parse('https://big.example.com/feed');
  const feedKey = 'https://big.example.com/feed';

  late AppDatabase db;
  late DriftPodcastRepository repository;
  late List<http.Request> requests;
  late http.Response Function(http.Request) handler;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    requests = [];
    handler = (_) => http.Response(feedOf(1200), 200);
    repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
        userAgent: 'test',
        // Small, so a feed of a few hundred KiB is "too large".
        maxBytes: 100 * 1024,
      ),
      clock: () => DateTime.utc(2026, 3, 1, 12),
    );
  });
  tearDown(() => db.close());

  Future<PodcastRow> row() => (db.select(
    db.podcasts,
  )..where((p) => p.feedUrl.equals(feedKey))).getSingle();
  Future<List<EpisodeRow>> episodes() =>
      (db.select(db.episodes)..where((e) => e.feedUrl.equals(feedKey))).get();
  Future<Podcast> stored() async =>
      (await repository.watchSubscriptions().first).single;

  test('subscribing to a feed over the limit keeps the newest 1.000 and '
      'stores that it is capped (S3, S4)', () async {
    final podcast = await repository.subscribe(feed);

    expect(await episodes(), hasLength(1000));
    expect(podcast.episodes, hasLength(1000));
    expect(podcast.totalEpisodes, 1200);
    expect(podcast.episodeCap, 1000);
    final r = await row();
    expect(r.feedEpisodeCount, 1200);
    expect(r.episodeCap, isNull);
    final read = await stored();
    expect(read.totalEpisodes, 1200);
    expect(read.episodeCap, 1000);
    expect(read.episodes, hasLength(1000));
    // The oldest 200 are the ones left out.
    expect((await episodes()).map((e) => e.guid), isNot(contains('g0')));
    expect((await episodes()).map((e) => e.guid), contains('g1199'));
  });

  test('a feed within the limit is stored whole and not capped (S6)', () async {
    handler = (_) => http.Response(feedOf(30), 200);
    await repository.subscribe(feed);
    expect(await episodes(), hasLength(30));
    expect((await row()).feedEpisodeCount, isNull);
    expect((await stored()).totalEpisodes, isNull);
  });

  test('a refresh keeps the cap, and the state of the episodes left out '
      '(S3)', () async {
    await repository.subscribe(feed);
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feedKey,
            guid: 'g5',
            played: const Value(true),
            updatedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'dev',
          ),
        );
    handler = (_) => http.Response(feedOf(1201), 200);

    final fresh = await repository.refresh(feed);

    expect(fresh.map((e) => e.guid), ['g1200']);
    expect(await episodes(), hasLength(1000));
    final r = await row();
    expect(r.feedEpisodeCount, 1201);
    expect(r.episodeCap, isNull);
    final states = await db.select(db.episodeStates).get();
    expect(states.map((s) => (s.guid, s.played)), [('g5', true)]);
  });

  test('a refresh whose feed now fits clears the capped state (S5)', () async {
    await repository.subscribe(feed);
    handler = (_) => http.Response(feedOf(40), 200);
    await repository.refresh(feed);
    expect((await row()).feedEpisodeCount, isNull);
    expect((await stored()).totalEpisodes, isNull);
  });
}
