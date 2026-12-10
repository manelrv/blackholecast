import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/big_feed.dart';
import '../../support/fake_credential_store.dart';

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

  group('load more (S5)', () {
    test('raises the cap by 1.000, re-reads the feed and keeps it', () async {
      await repository.subscribe(feed);
      requests.clear();

      await repository.loadMoreEpisodes(feed);

      expect(requests, hasLength(1));
      expect(await episodes(), hasLength(1200));
      final r = await row();
      expect(r.episodeCap, 2000);
      // Everything fits now: no longer capped.
      expect(r.feedEpisodeCount, isNull);
      final read = await stored();
      expect(read.totalEpisodes, isNull);
      expect(read.episodeCap, isNull);
    });

    test('is a full read even when the server would answer 304 or the body '
        'is the same', () async {
      await repository.subscribe(feed);
      handler = (request) => request.headers.containsKey('If-None-Match')
          ? http.Response('', 304)
          : http.Response(feedOf(1200), 200, headers: {'etag': '"v1"'});
      await repository.refresh(feed); // learns the etag
      requests.clear();

      await repository.loadMoreEpisodes(feed);

      expect(requests.single.headers.containsKey('If-None-Match'), isFalse);
      expect(await episodes(), hasLength(1200));
    });

    test('later refreshes keep the raised cap; a still larger feed stays '
        'capped at it', () async {
      handler = (_) => http.Response(feedOf(2500), 200);
      await repository.subscribe(feed);
      expect(await episodes(), hasLength(1000));

      await repository.loadMoreEpisodes(feed);
      expect(await episodes(), hasLength(2000));
      var read = await stored();
      expect((read.totalEpisodes, read.episodeCap), (2500, 2000));
      expect((await row()).episodeCap, 2000);

      handler = (_) => http.Response(feedOf(2501), 200);
      await repository.refresh(feed);

      expect(await episodes(), hasLength(2000));
      read = await stored();
      expect((read.totalEpisodes, read.episodeCap), (2501, 2000));
      expect((await row()).episodeCap, 2000);

      await repository.loadMoreEpisodes(feed);
      expect(await episodes(), hasLength(2501));
      expect((await stored()).totalEpisodes, isNull);
    });

    test('the episodes it brings count as old, not new: first seen at the '
        'epoch marker', () async {
      await repository.subscribe(feed);
      await repository.loadMoreEpisodes(feed);
      final g0 = (await episodes()).singleWhere((e) => e.guid == 'g0');
      expect(g0.firstSeenAt, loadedBackSeenAt);
    });

    test('a failure leaves the cap and the episodes as they were', () async {
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 503);

      await expectLater(
        repository.loadMoreEpisodes(feed),
        throwsA(isA<FeedFetchException>()),
      );

      expect((await row()).episodeCap, isNull);
      expect(await episodes(), hasLength(1000));
    });

    test('an unexpected 304 is a failure that changes nothing', () async {
      await repository.subscribe(feed);
      final podcast = await row();
      final stored0 = await episodes();
      handler = (_) => http.Response('', 304);

      await expectLater(
        repository.loadMoreEpisodes(feed),
        throwsA(isA<FeedFetchException>()),
      );

      expect((await row()).toJson(), podcast.toJson());
      expect(await episodes(), stored0);
    });

    test('a failed load more leaves no refresh problem', () async {
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 503);
      await expectLater(
        repository.loadMoreEpisodes(feed),
        throwsA(isA<FeedFetchException>()),
      );
      expect((await row()).refreshError, isNull);
    });

    test('an unreadable saved login changes nothing either, while an '
        'ordinary refresh still records it', () async {
      final store = FakeCredentialStore();
      final private = DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient((_) async => http.Response(feedOf(1200), 200)),
          userAgent: 'test',
          maxBytes: 100 * 1024,
        ),
        credentialStore: store,
      );
      await private.subscribe(
        feed,
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      final before = (await row()).toJson();
      store.failReads = true;

      await expectLater(
        private.loadMoreEpisodes(feed),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.unauthorized,
          ),
        ),
      );
      expect((await row()).toJson(), before);

      await expectLater(
        private.refresh(feed),
        throwsA(isA<FeedFetchException>()),
      );
      expect((await row()).refreshError, 'unauthorized');
    });

    test('a genuinely new episode in the response is new; only those from '
        'beyond the old window are marked loaded back', () async {
      await repository.subscribe(feed); // g200..g1199 stored
      handler = (_) => http.Response(feedOf(1250), 200);

      await repository.loadMoreEpisodes(feed);

      final seen = {
        for (final e in await episodes()) e.guid: e.firstSeenAt?.toUtc(),
      };
      expect(seen['g0'], loadedBackSeenAt);
      expect(seen['g199'], loadedBackSeenAt);
      expect(seen['g1200'], DateTime.utc(2026, 3, 1, 12));
      expect(seen['g1249'], DateTime.utc(2026, 3, 1, 12));
    });

    test('a podcast that is not subscribed is ignored', () async {
      await repository.loadMoreEpisodes(feed);
      expect(requests, isEmpty);
    });
  });
}
