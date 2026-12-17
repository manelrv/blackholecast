import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast_repository.dart'
    show PodcastNotSubscribedException, normalizeFeedUrl;
import 'package:blackholecast/domain/podcast.dart' show Episode;
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';

String feedXml(String title, List<String> guids) {
  final items = [
    for (final g in guids)
      '<item><title>Ep $g</title><guid>$g</guid>'
          '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0"><channel>'
      '<title>$title</title>$items</channel></rss>';
}

void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  const feedKey = 'https://a.example.com/feed';

  late AppDatabase db;
  late DriftPodcastRepository repository;
  late FakeCredentialStore credentials;
  late DateTime now;
  late List<http.Request> requests;
  late FutureOr<http.Response> Function(http.Request) handler;

  http.Response xml(
    String title,
    List<String> guids, {
    Map<String, String> headers = const {},
  }) => http.Response(
    feedXml(title, guids),
    200,
    headers: {'content-type': 'application/rss+xml', ...headers},
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 3, 1, 12);
    requests = [];
    handler = (_) => http.Response('', 404);
    credentials = FakeCredentialStore();
    repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
        userAgent: 'test',
      ),
      clock: () => now,
      credentialStore: credentials,
    );
  });
  tearDown(() => db.close());

  Future<PodcastRow> podcastRow([String key = feedKey]) =>
      (db.select(db.podcasts)..where((p) => p.feedUrl.equals(key))).getSingle();
  Future<List<EpisodeRow>> episodeRows([String key = feedKey]) =>
      (db.select(db.episodes)..where((e) => e.feedUrl.equals(key))).get();

  test('the funding link is stored on subscribe, updated and cleared by a '
      'refresh, and read back', () async {
    String withFunding(String? funding) =>
        '<?xml version="1.0"?><rss version="2.0" '
        'xmlns:podcast="https://podcastindex.org/namespace/1.0"><channel>'
        '<title>F</title>${funding ?? ''}<item><title>E</title><guid>g</guid>'
        '<enclosure url="https://cdn.example.com/g.mp3"/></item>'
        '</channel></rss>';
    http.Response body(String? funding) => http.Response(
      withFunding(funding),
      200,
      headers: {'content-type': 'application/rss+xml'},
    );
    handler = (_) => body(
      '<podcast:funding url="https://x.example.com/give">Give</podcast:funding>',
    );
    final subscribed = await repository.subscribe(feed);
    expect(subscribed.fundingUrl, 'https://x.example.com/give');
    var row = await podcastRow();
    expect(
      [row.fundingUrl, row.fundingText],
      ['https://x.example.com/give', 'Give'],
    );
    final read = (await repository.watchSubscriptions().first).single;
    expect(read.fundingUrl, 'https://x.example.com/give');
    expect(read.fundingText, 'Give');

    now = now.add(const Duration(minutes: 1));
    handler = (_) => body(
      '<podcast:funding url="https://y.example.com/">Other</podcast:funding>',
    );
    await repository.refresh(feed);
    row = await podcastRow();
    expect(
      [row.fundingUrl, row.fundingText],
      ['https://y.example.com/', 'Other'],
    );

    now = now.add(const Duration(minutes: 1));
    handler = (_) => body(null);
    await repository.refresh(feed);
    row = await podcastRow();
    expect([row.fundingUrl, row.fundingText], [null, null]);
  });

  test('the funding link keeps the feed spelling through store and read', () async {
    const raw = 'https://creator.test/donate?next=%2fmember&sig=AbC123';
    handler = (_) => http.Response(
      '<?xml version="1.0"?><rss version="2.0" '
      'xmlns:podcast="https://podcastindex.org/namespace/1.0"><channel>'
      '<title>F</title><podcast:funding url="${raw.replaceAll('&', '&amp;')}"/>'
      '<item><title>E</title><guid>g</guid>'
      '<enclosure url="https://cdn.example.com/g.mp3"/></item>'
      '</channel></rss>',
      200,
      headers: {'content-type': 'application/rss+xml'},
    );
    final subscribed = await repository.subscribe(feed);
    expect(subscribed.fundingUrl, raw);
    expect((await podcastRow()).fundingUrl, raw);
    expect(
      (await repository.watchSubscriptions().first).single.fundingUrl,
      raw,
    );
  });

  test('same-instant subscribe invalidates in-flight refresh', () async {
    handler = (_) => xml('Initial', ['initial']);
    await repository.subscribe(feed);
    final entered = Completer<void>();
    final release = Completer<void>();
    handler = (_) async {
      entered.complete();
      await release.future;
      return xml('Stale', ['stale']);
    };
    final pending = repository.refresh(feed);
    await entered.future;
    handler = (_) => xml('New subscription', ['new']);
    await repository.subscribe(feed); // same injected clock instant
    release.complete();
    await pending;
    expect((await podcastRow()).title, 'New subscription');
    expect((await episodeRows()).single.guid, 'new');
  });

  test('refreshAll reports progress: 0 first, then one per feed done, '
      'a failed feed included', () async {
    final other = Uri.parse('https://b.example.com/feed');
    handler = (_) => xml('Initial', ['g1']);
    await repository.subscribe(feed);
    await repository.subscribe(other);
    handler = (r) =>
        r.url == other ? http.Response('', 500) : xml('Same', ['g1']);
    final seen = <RefreshProgress>[];
    final summary = await repository.refreshAll(onProgress: seen.add);
    expect(summary.failed, 1);
    expect(seen, const [
      RefreshProgress(0, 2),
      RefreshProgress(1, 2),
      RefreshProgress(2, 2),
    ]);
  });

  test('a successful automatic refresh cannot silently drop a login', () async {
    handler = (_) => xml('Initial', ['initial'], headers: {'etag': 'v1'});
    await repository.subscribe(
      feed,
      credentials: const FeedCredentials(username: 'old', password: 'pw'),
    );
    final entered = Completer<void>();
    final release = Completer<void>();
    handler = (_) async {
      entered.complete();
      await release.future;
      return xml('Explicit login worked', ['new']);
    };
    const login = FeedCredentials(username: 'new', password: 'pw');
    final signingIn = repository.refresh(feed, credentials: login);
    await entered.future;
    now = now.add(const Duration(seconds: 1));
    handler = (_) => http.Response('', 304);
    await repository.refreshAll();
    release.complete();
    try {
      await signingIn;
    } on FeedFetchException {
      return; // A retryable failure instead of claiming success is okay.
    }
    expect(credentials.peek(feed)?.username, 'new');
  });

  test(
    'refresh cannot pair a new subscription row with stale credentials',
    () async {
      const oldLogin = FeedCredentials(username: 'old', password: 'pw');
      const newLogin = FeedCredentials(username: 'new', password: 'pw');
      handler = (_) => xml('Initial', ['initial']);
      await repository.subscribe(feed, credentials: oldLogin);
      now = now.add(const Duration(seconds: 1));
      final release = Completer<void>();
      credentials.writeGate = release.future;
      handler = (_) => xml('Replaced', ['new']);
      final subscribed = repository.subscribe(feed, credentials: newLogin);
      while ((await podcastRow()).title != 'Replaced') {
        await pumpEventQueue();
      }
      handler = (r) =>
          r.headers['Authorization'] ==
              'Basic ${base64.encode(utf8.encode('new:pw'))}'
          ? http.Response('', 304)
          : http.Response('', 401);
      final refreshing = repository.refresh(feed);
      final guarded = refreshing.then<Object>(
        (v) => v,
        onError: (Object e) => e,
      );
      await pumpEventQueue();
      release.complete();
      await subscribed;
      expect(await guarded, isNot(isA<FeedFetchException>()));
      expect((await podcastRow()).refreshError, isNull);
    },
  );

  group('refresh', () {
    test('inserts unknown GUIDs and returns exactly those', () async {
      handler = (_) => xml('Alpha', ['g1', 'g2']);
      await repository.subscribe(feed);
      handler = (_) => xml('Alpha', ['g3', 'g1', 'g2', 'g4']);
      now = DateTime.utc(2026, 3, 2);

      final fresh = await repository.refresh(feed);

      expect(fresh.map((e) => e.guid), ['g3', 'g4']);
      final stored = (await repository.watchSubscriptions().first).single;
      expect(stored.episodes.map((e) => e.guid), ['g3', 'g1', 'g2', 'g4']);
    });

    test('keeps first_seen_at of known episodes, stamps new ones', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      now = DateTime.utc(2026, 3, 5);
      handler = (_) => xml('Alpha', ['g1', 'g2']);
      await repository.refresh(feed);

      final rows = {for (final e in await episodeRows()) e.guid: e};
      expect(rows['g1']!.firstSeenAt, DateTime.utc(2026, 3, 1, 12));
      expect(rows['g2']!.firstSeenAt, DateTime.utc(2026, 3, 5));
    });

    test('updates metadata and existing episodes in place', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response(
        '<?xml version="1.0"?><rss version="2.0"><channel><title>Alpha 2'
        '</title><item><title>Renamed</title><guid>g1</guid>'
        '<enclosure url="https://cdn.example.com/g1.mp3" type="audio/mpeg"/>'
        '</item></channel></rss>',
        200,
      );
      final fresh = await repository.refresh(feed);

      expect(fresh, isEmpty);
      final stored = (await repository.watchSubscriptions().first).single;
      expect(stored.title, 'Alpha 2');
      expect(stored.episodes.single.title, 'Renamed');
    });

    test('sends the stored validators and a 304 writes no episodes', () async {
      handler = (_) =>
          xml('Alpha', ['g1'], headers: {'etag': '"v1"', 'last-modified': 'L'});
      await repository.subscribe(feed);
      final before = await episodeRows();
      handler = (_) => http.Response('', 304);
      now = DateTime.utc(2026, 3, 9);

      final fresh = await repository.refresh(feed);

      expect(fresh, isEmpty);
      expect(requests.last.headers['If-None-Match'], '"v1"');
      expect(requests.last.headers['If-Modified-Since'], 'L');
      expect(await episodeRows(), before);
      final row = await podcastRow();
      expect(row.etag, '"v1"');
      expect(row.lastRefreshedAt, DateTime.utc(2026, 3, 9));
      expect(row.refreshError, isNull);
    });

    test('an unchanged body hash writes no episodes and returns []', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final before = await episodeRows();
      final hash = (await podcastRow()).bodyHash;
      expect(hash, isNotNull);
      now = DateTime.utc(2026, 3, 9);
      handler = (_) => xml('Alpha', ['g1'], headers: {'etag': '"n"'});

      expect(await repository.refresh(feed), isEmpty);

      expect(await episodeRows(), before);
      final row = await podcastRow();
      expect(row.bodyHash, hash);
      expect(row.etag, '"n"');
      expect(row.lastRefreshedAt, DateTime.utc(2026, 3, 9));
    });

    test('a changed body stores the new hash and validators', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final hash = (await podcastRow()).bodyHash;
      handler = (_) => xml('Alpha', ['g1', 'g2'], headers: {'etag': '"2"'});
      await repository.refresh(feed);
      final row = await podcastRow();
      expect(row.bodyHash, isNot(hash));
      expect(row.etag, '"2"');
    });

    test('keeps a downloaded episode the feed dropped', () async {
      handler = (_) => xml('Alpha', ['g1', 'g2']);
      await repository.subscribe(feed);
      await db
          .into(db.downloads)
          .insert(
            DownloadsCompanion.insert(
              feedUrl: feedKey,
              guid: 'g2',
              localPath: 'x.mp3',
              state: 'downloaded',
              createdAt: now,
            ),
          );
      handler = (_) => xml('Alpha', ['g3']);
      final fresh = await repository.refresh(feed);

      expect(fresh.map((e) => e.guid), ['g3']);
      final guids = (await episodeRows()).map((e) => e.guid).toSet();
      expect(guids, {'g3', 'g2'});
    });

    test(
      'a failure records the problem and rethrows; success clears',
      () async {
        handler = (_) => xml('Alpha', ['g1']);
        await repository.subscribe(feed);
        final before = await episodeRows();
        handler = (_) => http.Response('', 500);

        await expectLater(
          repository.refresh(feed),
          throwsA(
            isA<FeedFetchException>().having(
              (e) => e.kind,
              'kind',
              FeedFetchErrorKind.httpStatus,
            ),
          ),
        );
        expect((await podcastRow()).refreshError, 'httpStatus');
        expect(await episodeRows(), before);
        expect(await repository.watchRefreshProblem(feed).first, isNotNull);

        handler = (_) => xml('Alpha', ['g1', 'g2']);
        await repository.refresh(feed);
        expect((await podcastRow()).refreshError, isNull);
        expect(await repository.watchRefreshProblem(feed).first, isNull);
      },
    );

    test('a failure of another kind stores its own name', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response('<html/>', 200);
      await expectLater(
        repository.refresh(feed),
        throwsA(isA<FeedFetchException>()),
      );
      expect((await podcastRow()).refreshError, 'notAFeed');
    });

    test(
      'an unexpected error becomes a fixed network FeedFetchException',
      () async {
        handler = (_) => xml('Alpha', ['g1']);
        await repository.subscribe(feed);
        handler = (_) => throw StateError('boom https://secret.example/?t=1');
        await expectLater(
          repository.refresh(feed),
          throwsA(
            isA<FeedFetchException>()
                .having((e) => e.kind, 'kind', FeedFetchErrorKind.network)
                .having((e) => e.toString(), 'text', isNot(contains('boom')))
                .having((e) => e.toString(), 'text', isNot(contains('secret'))),
          ),
        );
        expect((await podcastRow()).refreshError, 'network');
      },
    );

    test('unauthorized maps to RefreshProblem.unauthorized', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 401);
      await expectLater(
        repository.refresh(feed),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.unauthorized,
          ),
        ),
      );
      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.unauthorized,
      );
    });

    test('any other stored error maps to RefreshProblem.failed', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 404);
      await expectLater(
        repository.refresh(feed),
        throwsA(isA<FeedFetchException>()),
      );
      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.failed,
      );
    });

    test('watchRefreshProblem emits when the problem changes', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final seen = <RefreshProblem?>[];
      final sub = repository.watchRefreshProblem(feed).listen(seen.add);
      await pumpEventQueue();
      handler = (_) => http.Response('', 401);
      await repository.refresh(feed).onError((_, _) => const []);
      await pumpEventQueue();
      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed);
      await pumpEventQueue();
      await sub.cancel();
      expect(seen, [null, RefreshProblem.unauthorized, null]);
    });

    test('never changes added_at, updated_at, removed or device_id', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final before = await podcastRow();
      now = DateTime.utc(2027, 1, 1);
      handler = (_) => xml('Alpha 2', ['g1', 'g2']);
      await repository.refresh(feed);

      final after = await podcastRow();
      expect(after.title, 'Alpha 2');
      expect(after.addedAt, before.addedAt);
      expect(after.updatedAt, before.updatedAt);
      expect(after.deviceId, before.deviceId);
      expect(after.removed, isFalse);
    });

    test('does not touch an unsubscribed podcast', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      await repository.unsubscribe(feed);
      final before = await podcastRow();
      final episodesBefore = await episodeRows();
      requests.clear();
      handler = (_) => xml('Alpha 2', ['g1', 'g2']);

      expect(await repository.refresh(feed), isEmpty);

      expect(requests, isEmpty);
      expect(await podcastRow(), before);
      expect(await episodeRows(), episodesBefore);
    });

    test('never resurrects a podcast unsubscribed during the fetch', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final gate = Completer<void>();
      handler = (_) async {
        await gate.future;
        return xml('Alpha 2', ['g1', 'g2']);
      };
      final running = repository.refresh(feed);
      await pumpEventQueue();
      await repository.unsubscribe(feed);
      final tombstone = await podcastRow();
      gate.complete();

      expect(await running, isEmpty);

      expect(await podcastRow(), tombstone);
      expect(await repository.watchSubscriptions().first, isEmpty);
      expect((await episodeRows()).map((e) => e.guid), ['g1']);
    });

    test('an unknown feed returns [] without a request', () async {
      expect(await repository.refresh(feed), isEmpty);
      expect(requests, isEmpty);
    });

    test('uses stored credentials', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        feed,
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      requests.clear();
      handler = (_) => xml('Alpha', ['g1', 'g2']);
      await repository.refresh(feed);
      expect(
        requests.single.headers['Authorization'],
        'Basic ${base64.encode(utf8.encode('u:p'))}',
      );
    });

    test('explicit credentials win and are saved only after success', () async {
      credentials.seed(
        feed,
        const FeedCredentials(username: 'old', password: 'old'),
      );
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        feed,
        credentials: const FeedCredentials(username: 'old', password: 'old'),
      );
      requests.clear();
      const fresh = FeedCredentials(username: 'new', password: 'pw');

      handler = (_) => http.Response('', 401);
      await expectLater(
        repository.refresh(feed, credentials: fresh),
        throwsA(isA<FeedFetchException>()),
      );
      expect(
        requests.single.headers['Authorization'],
        'Basic ${base64.encode(utf8.encode('new:pw'))}',
      );
      expect(credentials.peek(feed)!.username, 'old');

      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed, credentials: fresh);
      expect(credentials.peek(feed)!.username, 'new');
    });

    test('a keychain write failure fails an explicit-login refresh', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.failWrites = true;
      await expectLater(
        repository.refresh(
          feed,
          credentials: const FeedCredentials(username: 'u', password: 'p'),
        ),
        throwsA(isA<FeedFetchException>()),
      );
      expect(credentials.peek(feed), isNull);
    });
  });

  group('explicit credentials are verified by a fresh 200', () {
    const login = FeedCredentials(username: 'new', password: 'pw');
    const oldLogin = FeedCredentials(username: 'old', password: 'old');

    Future<void> subscribedWithValidators() async {
      handler = (_) =>
          xml('Alpha', ['g1'], headers: {'etag': '"v1"', 'last-modified': 'L'});
      await repository.subscribe(feed, credentials: oldLogin);
      requests.clear();
    }

    test('sends no stored validators', () async {
      await subscribedWithValidators();
      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed, credentials: login);
      expect(requests.single.headers.containsKey('If-None-Match'), isFalse);
      expect(requests.single.headers.containsKey('If-Modified-Since'), isFalse);
    });

    test(
      'a 304 is a failure: nothing saved, old login and problem kept',
      () async {
        await subscribedWithValidators();
        await (db.update(
          db.podcasts,
        )).write(const PodcastsCompanion(refreshError: Value('unauthorized')));
        handler = (_) => http.Response('', 304);

        await expectLater(
          repository.refresh(feed, credentials: login),
          throwsA(
            isA<FeedFetchException>()
                .having((e) => e.kind, 'kind', FeedFetchErrorKind.httpStatus)
                .having((e) => e.statusCode, 'status', 304),
          ),
        );

        expect(credentials.peek(feed)!.username, 'old');
        expect((await podcastRow()).refreshError, 'unauthorized');
        expect(
          await repository.watchRefreshProblem(feed).first,
          RefreshProblem.unauthorized,
        );
      },
    );

    test('a fresh 200 saves the login and clears the problem', () async {
      await subscribedWithValidators();
      await (db.update(db.podcasts))
          .write(const PodcastsCompanion(refreshError: Value('unauthorized')));
      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed, credentials: login);
      expect(credentials.peek(feed)!.username, 'new');
      expect((await podcastRow()).refreshError, isNull);
    });
  });

  group('explicit sign-in', () {
    const login = FeedCredentials(username: 'new', password: 'pw');

    Future<void> subscribeAlpha() async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      requests.clear();
    }

    DriftPodcastRepository otherIsolate(String title, List<String> guids) =>
        DriftPodcastRepository(
          db,
          FeedFetcher(
            client: MockClient((_) async => xml(title, guids)),
            userAgent: 'test',
          ),
          clock: () => now,
        );

    test('an unknown feed throws a typed failure and saves nothing', () async {
      await expectLater(
        repository.refresh(feed, credentials: login),
        throwsA(isA<PodcastNotSubscribedException>()),
      );
      expect(requests, isEmpty);
      expect(credentials.writes, isEmpty);
    });

    test(
      'a tombstoned feed throws a typed failure and saves nothing',
      () async {
        await subscribeAlpha();
        await repository.unsubscribe(feed);
        credentials.writes.clear();
        await expectLater(
          repository.refresh(feed, credentials: login),
          throwsA(isA<PodcastNotSubscribedException>()),
        );
        expect(requests, isEmpty);
        expect(credentials.writes, isEmpty);
      },
    );

    test(
      'a change by another isolate retries once from a fresh snapshot',
      () async {
        await subscribeAlpha();
        final other = otherIsolate('Other', ['o1']);
        var calls = 0;
        handler = (_) async {
          if (++calls == 1) await other.subscribe(feed); // bumps the revision
          return xml('Signed in', ['g1', 'g2']);
        };

        await repository.refresh(feed, credentials: login);

        expect(calls, 2);
        expect(credentials.peek(feed)!.username, 'new');
        expect((await podcastRow()).title, 'Signed in');
        expect((await podcastRow()).refreshError, isNull);
      },
    );

    test(
      'still changed after the retry fails retryably, saving nothing',
      () async {
        await subscribeAlpha();
        final other = otherIsolate('Other', ['o1']);
        handler = (_) async {
          await other.subscribe(feed);
          return xml('Signed in', ['g1', 'g2']);
        };

        await expectLater(
          repository.refresh(feed, credentials: login),
          throwsA(
            isA<FeedFetchException>().having(
              (e) => e.kind,
              'kind',
              FeedFetchErrorKind.network,
            ),
          ),
        );
        expect(credentials.writes, isEmpty);
        expect((await podcastRow()).title, 'Other');
      },
    );

    test('holds the feed lock during the fetch: a subscribe waits', () async {
      await subscribeAlpha();
      final entered = Completer<void>();
      final release = Completer<void>();
      handler = (_) async {
        entered.complete();
        await release.future;
        return xml('Signed in', ['g1']);
      };
      final signingIn = repository.refresh(feed, credentials: login);
      await entered.future;
      handler = (_) => xml('Resubscribed', ['g1']);
      var subscribed = false;
      final resubscribe = repository
          .subscribe(feed)
          .then((_) => subscribed = true);
      await pumpEventQueue();
      expect(subscribed, isFalse);
      release.complete();
      await signingIn;
      await resubscribe;
      expect((await podcastRow()).title, 'Resubscribed');
    });
  });

  group('sign-in edge cases', () {
    const loginA = FeedCredentials(username: 'a', password: 'pw');
    const loginB = FeedCredentials(username: 'b', password: 'pw');
    const bound = Duration(milliseconds: 400);

    test('a gated failed sign-in skips refreshAll and releases waiting unsubscribe', () async {
      final other = Uri.parse('https://b.example.com/feed');
      handler = (_) => xml('Initial', ['g1']);
      await repository.subscribe(feed);
      await repository.subscribe(other);
      final entered = Completer<void>(), gate = Completer<void>();
      handler = (r) async {
        if (r.url == other) return xml('Other refreshed', ['g1', 'g2']);
        entered.complete();
        await gate.future;
        return http.Response('', 401);
      };
      final signIn = repository.refresh(feed, credentials: loginA);
      final checked = expectLater(signIn, throwsA(isA<FeedFetchException>()));
      await entered.future;
      var unsubscribed = false;
      final pendingRemove = repository
          .unsubscribe(feed)
          .then((_) => unsubscribed = true);
      try {
        final summary = await repository.refreshAll().timeout(bound);
        expect(summary.failed, 0);
        expect(summary.newEpisodes.single.feedUrl, other);
        expect(unsubscribed, isFalse);
        expect((await podcastRow()).removed, isFalse);
      } finally {
        gate.complete();
        await checked;
        await pendingRemove.timeout(bound);
      }
      expect((await podcastRow()).removed, isTrue);
      handler = (_) => xml('Resubscribed', ['g1']);
      await repository.subscribe(feed).timeout(bound);
      handler = (_) => xml('Refreshed', ['g1', 'g2']);
      expect((await repository.refresh(feed).timeout(bound)).single.guid, 'g2');
    });

    test(
      'refreshAll still skips after first of two sign-ins finishes',
      () async {
        handler = (_) => xml('Initial', ['g1']);
        await repository.subscribe(feed);
        final startedA = Completer<void>(), releaseA = Completer<void>();
        final startedB = Completer<void>(), releaseB = Completer<void>();
        handler = (r) async {
          final auth = r.headers['Authorization'];
          if (auth == 'Basic ${base64.encode(utf8.encode('a:pw'))}') {
            startedA.complete();
            await releaseA.future;
          } else if (!startedB.isCompleted) {
            startedB.complete();
            await releaseB.future;
          }
          return xml('Signed in', ['g1']);
        };
        final first = repository.refresh(feed, credentials: loginA);
        await startedA.future;
        final second = repository.refresh(feed, credentials: loginB);
        releaseA.complete();
        try {
          await first;
          await startedB.future;
          // A and B captured the gated handler already. A stray request
          // would get a prompt response, unless it is blocked on B's lock.
          handler = (_) => xml('Signed in', ['g1']);
          final summary = await repository.refreshAll().timeout(bound);
          expect(summary.failed, 0);
          expect(summary.newEpisodes, isEmpty);
        } finally {
          releaseB.complete();
          await second;
        }
      },
    );

    test('keychain write failure does not erase the sign-in prompt', () async {
      handler = (_) => xml('Initial', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 401);
      await expectLater(
        repository.refresh(feed),
        throwsA(isA<FeedFetchException>()),
      );
      final before = await podcastRow();
      expect(before.refreshError, 'unauthorized');
      credentials.failWrites = true;
      handler = (_) => xml('New', ['g1', 'g2']);
      await expectLater(
        repository.refresh(feed, credentials: loginA),
        throwsA(isA<FeedFetchException>()),
      );
      expect(credentials.peek(feed), isNull);
      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.unauthorized,
      );
    });

    test(
      'tombstoned during a successful sign-in response throws typed absence',
      () async {
        handler = (_) => xml('Initial', ['g1']);
        await repository.subscribe(feed);
        final other = DriftPodcastRepository(
          db,
          FeedFetcher(
            client: MockClient((_) async => http.Response('', 500)),
            userAgent: 'test',
          ),
        );
        handler = (_) async {
          await other.unsubscribe(feed);
          return xml('Sign-in response', ['g1', 'g2']);
        };
        await expectLater(
          repository.refresh(feed, credentials: loginA),
          throwsA(isA<PodcastNotSubscribedException>()),
        );
        expect(credentials.writes, isEmpty);
        expect((await podcastRow()).removed, isTrue);
      },
    );
  });

  group('revision', () {
    test('every write that changes the row increments it', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final seen = [(await podcastRow()).revision];
      handler = (_) => xml('Alpha', ['g1', 'g2']);
      await repository.refresh(feed); // success
      seen.add((await podcastRow()).revision);
      handler = (_) => http.Response('', 304);
      await repository.refresh(feed); // bookkeeping
      seen.add((await podcastRow()).revision);
      handler = (_) => http.Response('', 500);
      await repository.refresh(feed).onError((_, _) => const []); // failure
      seen.add((await podcastRow()).revision);
      await repository.unsubscribe(feed);
      seen.add((await podcastRow()).revision);
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      seen.add((await podcastRow()).revision);
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], greaterThan(seen[i - 1]), reason: 'step $i: $seen');
      }
    });

    test(
      'an unsubscribe of an unknown or removed feed changes nothing',
      () async {
        handler = (_) => xml('Alpha', ['g1']);
        await repository.subscribe(feed);
        await repository.unsubscribe(feed);
        final before = (await podcastRow()).revision;
        await repository.unsubscribe(feed);
        expect((await podcastRow()).revision, before);
      },
    );
  });

  group('a stale refresh never overwrites newer state', () {
    Future<void> subscribeAlpha() async {
      handler = (_) => xml('Alpha', ['g1'], headers: {'etag': '"v0"'});
      await repository.subscribe(feed);
    }

    /// Starts a refresh whose response waits for the returned completer.
    (Future<List<Episode>>, Completer<void>) gatedRefresh(
      http.Response Function() response, {
      DriftPodcastRepository? on,
    }) {
      final gate = Completer<void>();
      final previous = handler;
      handler = (_) async {
        await gate.future;
        return response();
      };
      final running = (on ?? repository).refresh(feed);
      // The request is in flight: later requests use the normal handler.
      Future<void>.delayed(Duration.zero).then((_) => handler = previous);
      return (running, gate);
    }

    test('a newer subscribe wins', () async {
      await subscribeAlpha();
      now = DateTime.utc(2026, 3, 1, 13);
      final (running, gate) = gatedRefresh(() => xml('Old', ['g1', 'old']));
      await pumpEventQueue();
      handler = (_) => xml('New', ['g1', 'g2']);
      now = DateTime.utc(2026, 3, 1, 14);
      await repository.subscribe(feed);
      gate.complete();

      expect(await running, isEmpty);
      final stored = (await repository.watchSubscriptions().first).single;
      expect(stored.title, 'New');
      expect(stored.episodes.map((e) => e.guid), ['g1', 'g2']);
    });

    test('a newer subscribe in another isolate (instance) wins', () async {
      await subscribeAlpha();
      final other = DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient((r) async => xml('New', ['g1', 'g2'])),
          userAgent: 'test',
        ),
        clock: () => DateTime.utc(2026, 3, 1, 14),
      );
      final (running, gate) = gatedRefresh(() => xml('Old', ['g1', 'old']));
      await pumpEventQueue();
      await other.subscribe(feed);
      gate.complete();

      expect(await running, isEmpty);
      expect((await podcastRow()).title, 'New');
      expect((await episodeRows()).map((e) => e.guid).toSet(), {'g1', 'g2'});
    });

    test('unsubscribe then resubscribe during a refresh wins', () async {
      await subscribeAlpha();
      final (running, gate) = gatedRefresh(() => xml('Old', ['g1', 'old']));
      await pumpEventQueue();
      now = DateTime.utc(2026, 3, 1, 14);
      await repository.unsubscribe(feed);
      now = DateTime.utc(2026, 3, 1, 15);
      handler = (_) => xml('New', ['g9']);
      await repository.subscribe(feed);
      gate.complete();

      expect(await running, isEmpty);
      expect((await podcastRow()).title, 'New');
      expect((await episodeRows()).map((e) => e.guid), ['g9']);
    });

    test('an old failure does not restore the problem', () async {
      await subscribeAlpha();
      final gate = Completer<void>();
      handler = (_) async {
        await gate.future;
        return http.Response('', 401);
      };
      final running = repository.refresh(feed);
      final failed = expectLater(running, throwsA(isA<FeedFetchException>()));
      await pumpEventQueue();
      now = DateTime.utc(2026, 3, 1, 14);
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      gate.complete();
      await failed;

      expect((await podcastRow()).refreshError, isNull);
      expect(await repository.watchRefreshProblem(feed).first, isNull);
    });

    test('an equal-hash result does not write old validators', () async {
      await subscribeAlpha();
      final gate = Completer<void>();
      handler = (_) async {
        await gate.future;
        return xml('Alpha', ['g1'], headers: {'etag': '"stale"'});
      };
      final running = repository.refresh(feed);
      await pumpEventQueue();
      now = DateTime.utc(2026, 3, 1, 14);
      handler = (_) => xml('Alpha', ['g1'], headers: {'etag': '"fresh"'});
      await repository.subscribe(feed);
      gate.complete();
      await running;

      expect((await podcastRow()).etag, '"fresh"');
    });
  });

  group('credential changes follow their subscription', () {
    const login = FeedCredentials(username: 'new', password: 'pw');

    test(
      'a delayed unsubscribe delete does not erase a later resubscribe login',
      () async {
        handler = (_) => xml('Alpha', ['g1']);
        await repository.subscribe(
          feed,
          credentials: const FeedCredentials(username: 'old', password: 'old'),
        );
        final gate = Completer<void>();
        credentials.deleteGate = gate.future;
        final unsubscribed = repository.unsubscribe(feed);
        await pumpEventQueue();
        final resubscribed = repository.subscribe(feed, credentials: login);
        await pumpEventQueue();
        gate.complete();
        await unsubscribed;
        await resubscribed;

        expect(credentials.peek(feed)!.username, 'new');
        expect((await podcastRow()).removed, isFalse);
      },
    );

    test('a delayed refresh write does not outlive an unsubscribe', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final gate = Completer<void>();
      credentials.writeGate = gate.future;
      final refreshing = repository.refresh(feed, credentials: login);
      await pumpEventQueue();
      final unsubscribed = repository.unsubscribe(feed);
      await pumpEventQueue();
      gate.complete();
      await refreshing;
      await unsubscribed;

      expect(credentials.peek(feed), isNull);
      expect((await podcastRow()).removed, isTrue);
    });
  });

  group('typed, redacted errors', () {
    test(
      'a percent escape that is not valid UTF-8 in the userinfo is invalidUrl',
      () async {
        handler = (_) => xml('Alpha', ['g1']);
        await expectLater(
          repository.subscribe(
            Uri.parse('https://us%FFer:pw@a.example.com/feed'),
          ),
          throwsA(
            isA<FeedFetchException>()
                .having((e) => e.kind, 'kind', FeedFetchErrorKind.invalidUrl)
                .having((e) => e.toString(), 'text', isNot(contains('us%FF'))),
          ),
        );
        expect(requests, isEmpty);
        expect(await db.select(db.podcasts).get(), isEmpty);
      },
    );
  });

  group('R4-004 unreadable keychain', () {
    const login = FeedCredentials(username: 'u', password: 'p');

    test('refreshAll sends no request and records loginUnreadable', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      credentials.failReads = true;
      requests.clear();

      final summary = await repository.refreshAll();

      expect(summary.failed, 0);
      expect(summary.attempted, 0);
      expect(requests, isEmpty);
      expect((await podcastRow()).refreshError, 'loginUnreadable');
      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.loginUnreadable,
      );
      expect(await repository.watchLoginUnreadableFeeds().first, {
        normalizeFeedUrl(feed),
      });
    });

    test('the loginUnreadable problem clears when the keychain reads '
        'again and the refresh succeeds', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      credentials.failReads = true;
      await repository.refreshAll();
      credentials.failReads = false;

      await repository.refreshAll();

      expect(await repository.watchRefreshProblem(feed).first, isNull);
      expect(await repository.watchLoginUnreadableFeeds().first, isEmpty);
    });

    test('refreshAll keeps an unauthorized problem as it was', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      credentials.failReads = true;
      await repository.refresh(feed).onError((_, _) => const []);
      expect((await podcastRow()).refreshError, 'unauthorized');

      await repository.refreshAll();

      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.unauthorized,
      );
    });

    test('refreshAll counts it as neither refreshed nor failed', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      await repository.subscribe(Uri.parse('https://b.example.com/feed'));
      credentials.failReads = true;
      requests.clear();

      final summary = await repository.refreshAll();

      expect(summary.failed, 0);
      expect(summary.attempted, 1);
      expect(requests.map((r) => r.url.host), ['b.example.com']);
    });

    test('a feed without a stored login never reads the keychain', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.failReads = true;
      handler = (_) => xml('Alpha', ['g1', 'g2']);
      expect((await repository.refresh(feed)).map((e) => e.guid), ['g2']);
    });
  });

  group('unreadable keychain on a user-initiated refresh', () {
    const login = FeedCredentials(username: 'u', password: 'p');

    test('records unauthorized and throws it, without a request', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      credentials.failReads = true;
      requests.clear();

      await expectLater(
        repository.refresh(feed),
        throwsA(
          isA<FeedFetchException>()
              .having((e) => e.kind, 'kind', FeedFetchErrorKind.unauthorized)
              .having((e) => e.toString(), 'text', isNot(contains('u:p'))),
        ),
      );

      expect(requests, isEmpty);
      expect((await podcastRow()).refreshError, 'unauthorized');
      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.unauthorized,
      );
    });

    test('a successful sign-in then overwrites the entry', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      credentials.failReads = true;
      await repository.refresh(feed).onError((_, _) => const []);
      const fresh = FeedCredentials(username: 'new', password: 'pw');

      await repository.refresh(feed, credentials: fresh);

      expect(credentials.peek(feed)!.username, 'new');
      expect((await podcastRow()).refreshError, isNull);
      expect((await podcastRow()).usesCredentials, isTrue);
    });
  });

  group('the credentials flag follows its own revision', () {
    DriftPodcastRepository second(
      String title,
      List<String> guids, {
      FakeCredentialStore? store,
    }) => DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((_) async => xml(title, guids)),
        userAgent: 'test',
      ),
      clock: () => now,
      credentialStore: store,
    );

    test('a delayed sign-in does not enable the flag on a newer '
        'credential-free subscription, and is retried', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      requests.clear();
      final gate = Completer<void>();
      credentials.writeGate = gate.future;
      handler = (_) => xml('Signed in', ['g1', 'g2']);
      final signIn = repository.refresh(
        feed,
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      while (credentials.writes.isEmpty) {
        await pumpEventQueue();
      }
      // Another isolate subscribes again, without a login, meanwhile.
      await second('Newer', ['n1']).subscribe(feed);
      expect((await podcastRow()).usesCredentials, isFalse);
      gate.complete();

      await signIn;

      // The first attempt was superseded and not reported as a success: the
      // sign-in ran again on the newer subscription.
      expect(requests, hasLength(2));
      expect((await podcastRow()).title, 'Signed in');
      expect((await podcastRow()).usesCredentials, isTrue);
      expect(credentials.peek(feed)!.username, 'u');
    });

    test('a sign-in superseded again fails retryably and leaves the flag '
        'alone', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final other = second('Newer', ['n1']);
      // Every keychain write is followed by a newer subscribe.
      credentials.onWrite = () => other.subscribe(feed);
      handler = (_) => xml('Signed in', ['g1', 'g2']);

      await expectLater(
        repository.refresh(
          feed,
          credentials: const FeedCredentials(username: 'u', password: 'p'),
        ),
        throwsA(isA<FeedFetchException>()),
      );

      expect(credentials.writes, hasLength(2));
      expect((await podcastRow()).usesCredentials, isFalse);
    });

    test('a delayed failed delete does not clear a newer credentialed '
        "subscription's flag", () async {
      const loginA = FeedCredentials(username: 'a', password: 'pw');
      const loginB = FeedCredentials(username: 'b', password: 'pw');
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: loginA);
      final gate = Completer<void>();
      credentials.deleteGate = gate.future;
      credentials.failDeletes = true;
      // Subscribes without a login: its keychain delete is delayed.
      final plain = repository.subscribe(feed);
      while (credentials.deletes.isEmpty) {
        await pumpEventQueue();
      }
      // Meanwhile another isolate subscribes with a login.
      await second('Newer', [
        'n1',
      ], store: credentials).subscribe(feed, credentials: loginB);
      expect((await podcastRow()).usesCredentials, isTrue);
      gate.complete();
      await plain;

      expect((await podcastRow()).usesCredentials, isTrue);
      expect(credentials.peek(feed)!.username, 'b');
    });
  });

  group('R1-004 uses_credentials', () {
    const login = FeedCredentials(username: 'u', password: 'p');
    Future<bool> uses() async => (await podcastRow()).usesCredentials;

    test('follows subscribe, sign-in and unsubscribe', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      expect(await uses(), isFalse);
      await repository.subscribe(feed, credentials: login);
      expect(await uses(), isTrue);
      await repository.subscribe(feed);
      expect(await uses(), isFalse);
      await repository.refresh(feed, credentials: login);
      expect(await uses(), isTrue);
      await repository.unsubscribe(feed);
      expect(await uses(), isFalse);
    });

    test('stays false when the login could not be saved', () async {
      handler = (_) => xml('Alpha', ['g1']);
      credentials.failWrites = true;
      await repository.subscribe(feed, credentials: login);
      expect(await uses(), isFalse);
    });

    test('a failed sign-in does not set it', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 401);
      await repository
          .refresh(feed, credentials: login)
          .onError((_, _) => const []);
      expect(await uses(), isFalse);
    });

    test('a login left by a failed delete is never reused', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed, credentials: login);
      credentials.failDeletes = true;
      await repository.unsubscribe(feed);
      expect(credentials.peek(feed), isNotNull);
      await repository.subscribe(feed);
      requests.clear();
      handler = (_) => xml('Alpha', ['g1', 'g2']);

      await repository.refresh(feed);

      expect(requests.single.headers.containsKey('Authorization'), isFalse);
    });
  });

  group('R4-003 sign-in failures keep the unauthorized notice', () {
    const login = FeedCredentials(username: 'u', password: 'p');

    Future<void> unauthorizedFeed() async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      await (db.update(db.podcasts))
          .write(const PodcastsCompanion(refreshError: Value('unauthorized')));
    }

    test('a non-auth failure leaves the stored unauthorized', () async {
      await unauthorizedFeed();
      handler = (_) => http.Response('', 500);
      await expectLater(
        repository.refresh(feed, credentials: login),
        throwsA(isA<FeedFetchException>()),
      );
      expect((await podcastRow()).refreshError, 'unauthorized');
      expect(
        await repository.watchRefreshProblem(feed).first,
        RefreshProblem.unauthorized,
      );
    });

    test('an unexpected error also leaves it', () async {
      await unauthorizedFeed();
      handler = (_) => throw StateError('boom');
      await expectLater(
        repository.refresh(feed, credentials: login),
        throwsA(isA<FeedFetchException>()),
      );
      expect((await podcastRow()).refreshError, 'unauthorized');
    });

    test('a failure over another stored error still records itself', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      await (db.update(db.podcasts))
          .write(const PodcastsCompanion(refreshError: Value('network')));
      handler = (_) => http.Response('', 500);
      await repository
          .refresh(feed, credentials: login)
          .onError((_, _) => const []);
      expect((await podcastRow()).refreshError, 'httpStatus');
    });

    test('an automatic refresh failure still replaces it', () async {
      await unauthorizedFeed();
      handler = (_) => http.Response('', 500);
      await repository.refresh(feed).onError((_, _) => const []);
      expect((await podcastRow()).refreshError, 'httpStatus');
    });
  });

  group('R4-002 episodes the user still needs survive a refresh', () {
    Future<void> subscribeTwo() async {
      handler = (_) => xml('Alpha', ['g1', 'g2', 'g3', 'g4']);
      await repository.subscribe(feed);
    }

    Future<Set<String>> guids() async =>
        (await episodeRows()).map((e) => e.guid).toSet();

    test('keeps a dropped episode that is in the Up Next queue', () async {
      await subscribeTwo();
      await db
          .into(db.queueItems)
          .insert(
            QueueItemsCompanion.insert(
              feedUrl: feedKey,
              guid: 'g2',
              position: 0,
              addedAt: now,
            ),
          );
      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed);
      expect(await guids(), {'g1', 'g2'});
    });

    test('keeps a dropped episode that was started', () async {
      await subscribeTwo();
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: feedKey,
              guid: 'g3',
              positionMs: const Value(5000),
              updatedAt: now,
              deviceId: 'd',
            ),
          );
      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed);
      expect(await guids(), {'g1', 'g3'});
    });

    test('drops played, unstarted and unrelated episodes', () async {
      await subscribeTwo();
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: feedKey,
              guid: 'g2',
              positionMs: const Value(5000),
              played: const Value(true),
              updatedAt: now,
              deviceId: 'd',
            ),
          );
      await db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: feedKey,
              guid: 'g3',
              updatedAt: now,
              deviceId: 'd',
            ),
          );
      handler = (_) => xml('Alpha', ['g1']);
      await repository.refresh(feed);
      expect(await guids(), {'g1'});
    });

    test(
      'kept episodes go after the feed episodes; subscribe keeps them too',
      () async {
        await subscribeTwo();
        await db
            .into(db.queueItems)
            .insert(
              QueueItemsCompanion.insert(
                feedUrl: feedKey,
                guid: 'g4',
                position: 0,
                addedAt: now,
              ),
            );
        handler = (_) => xml('Alpha', ['g1', 'g5']);
        await repository.refresh(feed);
        var rows = await (db.select(
          db.episodes,
        )..orderBy([(e) => OrderingTerm.asc(e.feedIndex)])).get();
        expect(rows.map((e) => e.guid), ['g1', 'g5', 'g4']);

        handler = (_) => xml('Alpha', ['g1']);
        await repository.subscribe(feed);
        rows = await (db.select(
          db.episodes,
        )..orderBy([(e) => OrderingTerm.asc(e.feedIndex)])).get();
        expect(rows.map((e) => e.guid), ['g1', 'g4']);
      },
    );
  });

  group('subscribe records refresh state and credentials', () {
    test('stores validators, hash, last_refreshed_at, no error', () async {
      handler = (_) =>
          xml('Alpha', ['g1'], headers: {'etag': '"v"', 'last-modified': 'L'});
      await repository.subscribe(feed);
      final row = await podcastRow();
      expect(row.etag, '"v"');
      expect(row.lastModified, 'L');
      expect(row.bodyHash, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(row.lastRefreshedAt, now);
      expect(row.refreshError, isNull);
      expect((await episodeRows()).single.firstSeenAt, now);
    });

    test('re-subscribing clears a stored refresh error', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      await (db.update(db.podcasts))
          .write(const PodcastsCompanion(refreshError: Value('network')));
      await repository.subscribe(feed);
      expect((await podcastRow()).refreshError, isNull);
    });

    test('saves explicit credentials after success', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        feed,
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      expect(credentials.peek(feed)!.username, 'u');
      expect(credentials.peek(feed)!.password, 'p');
    });

    test('saves the URL userinfo after success', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        Uri.parse('https://us%40er:p%3Aw@a.example.com/feed'),
      );
      expect(credentials.peek(feed)!.username, 'us@er');
      expect(credentials.peek(feed)!.password, 'p:w');
      expect((await podcastRow()).feedUrl, feedKey);
    });

    test('explicit credentials win over the URL userinfo', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        Uri.parse('https://x:y@a.example.com/feed'),
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      expect(credentials.peek(feed)!.username, 'u');
    });

    test('deletes stored credentials when none were given', () async {
      credentials.seed(
        feed,
        const FeedCredentials(username: 'u', password: 'p'),
      );
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      expect(credentials.peek(feed), isNull);
    });

    test('saves nothing and keeps the old ones when the fetch fails', () async {
      credentials.seed(
        feed,
        const FeedCredentials(username: 'old', password: 'old'),
      );
      handler = (_) => http.Response('', 401);
      await expectLater(
        repository.subscribe(
          feed,
          credentials: const FeedCredentials(username: 'new', password: 'x'),
        ),
        throwsA(isA<FeedFetchException>()),
      );
      expect(credentials.writes, isEmpty);
      expect(credentials.deletes, isEmpty);
      expect(credentials.peek(feed)!.username, 'old');
    });

    test('a keychain failure does not fail the subscription', () async {
      credentials.failWrites = true;
      credentials.failDeletes = true;
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        feed,
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      await repository.subscribe(feed);
      expect(
        (await repository.watchSubscriptions().first).single.title,
        'Alpha',
      );
    });

    test('subscribe keeps its previous behavior: replace, added_at kept, '
        'updated_at and device_id stamped', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      final first = await podcastRow();
      now = DateTime.utc(2026, 4, 1);
      handler = (_) => xml('Alpha v2', ['g2']);
      await repository.subscribe(feed);

      final row = await podcastRow();
      expect(row.title, 'Alpha v2');
      expect(row.addedAt, first.addedAt);
      expect(row.updatedAt, DateTime.utc(2026, 4, 1));
      expect(row.deviceId, first.deviceId);
      expect((await episodeRows()).map((e) => e.guid), ['g2']);
    });

    test('unsubscribe deletes the stored credentials', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(
        feed,
        credentials: const FeedCredentials(username: 'u', password: 'p'),
      );
      await repository.unsubscribe(Uri.parse('HTTPS://A.example.com:443/feed'));
      expect(credentials.peek(feed), isNull);
    });

    test('a keychain failure does not fail the unsubscribe', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.failDeletes = true;
      await repository.unsubscribe(feed);
      expect(await repository.watchSubscriptions().first, isEmpty);
    });
  });

  group('refreshAll', () {
    Uri feedAt(int i) => Uri.parse('https://h$i.example.com/feed');

    test(
      'refreshes every active podcast and returns the new episodes',
      () async {
        handler = (r) => xml('P ${r.url.host}', ['g1']);
        await repository.subscribe(feedAt(1));
        await repository.subscribe(feedAt(2));
        handler = (r) => xml('P ${r.url.host}', ['g1', 'n-${r.url.host}']);

        final summary = await repository.refreshAll();

        expect(summary.failed, 0);
        expect(
          {
            for (final n in summary.newEpisodes)
              (n.feedUrl.host, n.podcastTitle, n.episode.guid),
          },
          {
            ('h1.example.com', 'P h1.example.com', 'n-h1.example.com'),
            ('h2.example.com', 'P h2.example.com', 'n-h2.example.com'),
          },
        );
      },
    );

    test('counts failures and continues with the others', () async {
      handler = (r) => xml('P', ['g1']);
      for (var i = 1; i <= 3; i++) {
        await repository.subscribe(feedAt(i));
      }
      handler = (r) => r.url.host == 'h2.example.com'
          ? http.Response('', 500)
          : xml('P', ['g1', 'g2']);

      final summary = await repository.refreshAll();

      expect(summary.failed, 1);
      expect(summary.attempted, 3);
      expect(summary.newEpisodes, hasLength(2));
      expect(
        (await podcastRow('https://h2.example.com/feed')).refreshError,
        'httpStatus',
      );
      expect((await episodeRows('https://h3.example.com/feed')), hasLength(2));
    });

    test('skips tombstoned podcasts', () async {
      handler = (r) => xml('P', ['g1']);
      await repository.subscribe(feedAt(1));
      await repository.subscribe(feedAt(2));
      await repository.unsubscribe(feedAt(2));
      requests.clear();

      await repository.refreshAll();

      expect(requests.map((r) => r.url.host), ['h1.example.com']);
    });

    test('with no subscriptions returns an empty summary', () async {
      final summary = await repository.refreshAll();
      expect(summary.newEpisodes, isEmpty);
      expect(summary.failed, 0);
    });

    test('runs at most 4 feeds at once', () async {
      handler = (r) => xml('P', ['g1']);
      for (var i = 1; i <= 10; i++) {
        await repository.subscribe(feedAt(i));
      }
      var inFlight = 0;
      var peak = 0;
      handler = (r) async {
        inFlight++;
        if (inFlight > peak) peak = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        inFlight--;
        return xml('P', ['g1']);
      };

      final summary = await repository.refreshAll();

      expect(summary.failed, 0);
      expect(peak, 4);
    });
  });

  group('B2 refreshAll reports whether it reached the network', () {
    test('a feed that answers with an error status reached it', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => http.Response('', 500);

      final summary = await repository.refreshAll();

      expect(summary.allFailed, isTrue);
      expect(summary.reachedNetwork, isTrue);
    });

    test('an offline run did not', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      handler = (_) => throw http.ClientException('offline');

      final summary = await repository.refreshAll();

      expect(summary.allFailed, isTrue);
      expect(summary.reachedNetwork, isFalse);
    });

    test('a successful feed reached it', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);

      expect((await repository.refreshAll()).reachedNetwork, isTrue);
    });

    test('nothing attempted reached nothing', () async {
      expect((await repository.refreshAll()).reachedNetwork, isFalse);
    });
  });

  group('B3 explicit sign-in and an unreadable keychain entry', () {
    const login = FeedCredentials(username: 'u', password: 'p');

    test('a failed write deletes the entry and retries once', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.writesFailUntilDelete = true;
      credentials.writes.clear();

      await repository.refresh(feed, credentials: login);

      expect(credentials.peek(feed)!.username, 'u');
      expect(credentials.writes, hasLength(2));
      expect(credentials.deletes.last, feed);
      expect((await podcastRow()).usesCredentials, isTrue);
    });

    test('a retry that fails too still fails the sign-in', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.failWrites = true;
      credentials.writes.clear();

      await expectLater(
        repository.refresh(feed, credentials: login),
        throwsA(isA<FeedFetchException>()),
      );

      expect(credentials.writes, hasLength(2));
      expect(credentials.peek(feed), isNull);
    });

    test('a delete that fails too fails the sign-in without a retry', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.failWrites = true;
      credentials.failDeletes = true;
      credentials.writes.clear();

      await expectLater(
        repository.refresh(feed, credentials: login),
        throwsA(isA<FeedFetchException>()),
      );

      expect(credentials.writes, hasLength(1));
    });

    test('a write that works is not retried and deletes nothing', () async {
      handler = (_) => xml('Alpha', ['g1']);
      await repository.subscribe(feed);
      credentials.writes.clear();
      credentials.deletes.clear();

      await repository.refresh(feed, credentials: login);

      expect(credentials.writes, hasLength(1));
      expect(credentials.deletes, isEmpty);
    });
  });
}
