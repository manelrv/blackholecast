import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/row_mapping.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_playback_settings_repository.dart';

String _feedXml(String title, List<String> guids) {
  final items = [
    for (final g in guids)
      '<item><title>Ep $g</title><guid>$g</guid>'
          '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0"><channel>'
      '<title>$title</title>$items</channel></rss>';
}

String _episode(Episode e) => [
  e.guid,
  e.title,
  e.description,
  e.link,
  e.imageUrl,
  e.enclosure.url,
  e.enclosure.lengthBytes,
  e.enclosure.mimeType,
  e.publishedAt?.toIso8601String(),
  e.duration,
  e.season,
  e.seasonName,
  e.number,
  e.numberDisplay,
  e.type,
  e.explicit,
  [for (final t in e.transcripts) '${t.url} ${t.mimeType}'],
  e.chapters?.url,
].join('|');

String _podcast(Podcast p) => [
  p.feedUrl,
  p.title,
  p.author,
  p.description,
  p.link,
  p.imageUrl,
  p.language,
  p.type,
  p.fundingUrl,
  p.fundingText,
  p.addedAt?.toIso8601String(),
  [for (final e in p.episodes) _episode(e)],
].join('\n');

List<String> _fingerprint(List<Podcast> list) => [
  for (final p in list) _podcast(p),
];

void main() {
  late Map<String, String> feeds;

  /// Feeds whose server answers 304 to a conditional request.
  final notModified = <String>{};

  /// Fetches of a host wait for its gate, when there is one.
  final gates = <String, Completer<void>>{};
  late AppDatabase db;
  late DateTime now;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 3, 1, 12);
    feeds = {};
    gates.clear();
    notModified.clear();
  });
  tearDown(() => db.close());

  var fetchDelay = Duration.zero;

  DriftPodcastRepository repo() {
    final client = MockClient((request) async {
      await Future<void>.delayed(fetchDelay);
      await gates[request.url.host]?.future;
      final key = normalizeFeedUrl(request.url).toString();
      if (notModified.contains(key) &&
          request.headers['If-None-Match'] != null) {
        return http.Response('', 304);
      }
      final body = feeds[key];
      return body == null
          ? http.Response('', 404)
          : http.Response(
              body,
              200,
              headers: {
                'content-type': 'application/rss+xml; charset=utf-8',
                'etag': '"v1"',
              },
            );
    });
    return DriftPodcastRepository(
      db,
      FeedFetcher(client: client, userAgent: 'test'),
      clock: () => now,
    );
  }

  /// The list the way the stream built it before it was incremental: every
  /// podcast row, then every episode in `feed_index` order.
  Future<List<Podcast>> fullLoad() async {
    final rows = await (db.select(
      db.podcasts,
    )..where((p) => p.removed.equals(false))).get();
    rows.sort((a, b) {
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle != 0 ? byTitle : a.feedUrl.compareTo(b.feedUrl);
    });
    final episodes = await (db.select(
      db.episodes,
    )..orderBy([(e) => OrderingTerm.asc(e.feedIndex)])).get();
    return [
      for (final r in rows)
        podcastFromRow(r, [
          for (final e in episodes)
            if (e.feedUrl == r.feedUrl) episodeFromRow(e),
        ]),
    ];
  }

  Uri uri(String name) => Uri.parse('https://$name.example.com/feed');

  /// Waits until the stream settles after a write.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  test('every emission equals a full load: subscribe, refresh with changed '
      'episodes, download of an unknown episode, unsubscribe', () async {
    final repository = repo();
    final emissions = <List<Podcast>>[];
    final sub = repository.watchSubscriptions().listen(emissions.add);
    addTearDown(sub.cancel);
    await settle();

    Future<void> expectCurrent() async {
      await settle();
      expect(_fingerprint(emissions.last), _fingerprint(await fullLoad()));
    }

    feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
    feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1']);
    await repository.subscribe(uri('a'));
    await expectCurrent();
    await repository.subscribe(uri('b'));
    await expectCurrent();
    expect(emissions.last.map((p) => p.episodes.length), [2, 1]);

    // A refresh that adds, drops and reorders episodes.
    feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a3', 'a2']);
    await repository.refresh(uri('a'));
    await expectCurrent();
    expect(emissions.last.first.episodes.map((e) => e.guid), ['a3', 'a2']);

    // A refresh with the same episodes but another title.
    feeds['https://b.example.com/feed'] = _feedXml('Bravo 2', ['b1']);
    await repository.refresh(uri('b'));
    await expectCurrent();

    // The download manager stores an episode the feed does not have.
    final dir = await Directory.systemTemp.createTemp('incremental_test');
    addTearDown(() => dir.delete(recursive: true));
    final manager = DriftDownloadManager(
      db,
      FakeDownloader(dir.path),
      FakePlaybackSettingsRepository(),
      userAgent: 't',
    );
    addTearDown(manager.dispose);
    await manager.start();
    final unknown = Episode(
      guid: 'gone',
      title: 'Gone from the feed',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/gone.mp3')),
    );
    await manager.enqueue(
      Podcast(feedUrl: uri('a'), title: 'Alpha', episodes: [unknown]),
      unknown,
    );
    await expectCurrent();
    expect(emissions.last.first.episodes.map((e) => e.guid), [
      'a3',
      'a2',
      'gone',
    ]);

    await repository.unsubscribe(uri('a'));
    await expectCurrent();
    expect(emissions.last.map((p) => p.title), ['Bravo 2']);
  });

  test('a feed that did not change keeps its episode list instance', () async {
    final repository = repo();
    feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
    feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1']);
    await repository.subscribe(uri('a'));
    await repository.subscribe(uri('b'));

    final emissions = <List<Podcast>>[];
    final sub = repository.watchSubscriptions().listen(emissions.add);
    addTearDown(sub.cancel);
    await settle();
    final before = emissions.last;

    feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1', 'b2']);
    await repository.refresh(uri('b'));
    await settle();
    final after = emissions.last;

    expect(emissions.length, greaterThan(1));
    expect(identical(after[0].episodes, before[0].episodes), isTrue);
    expect(identical(after[1].episodes, before[1].episodes), isFalse);
    expect(after[1].episodes.map((e) => e.guid), ['b1', 'b2']);
  });

  test('a refresh that rewrites a feed with identical row ids still shows '
      'the new content', () async {
    // The only feed: delete + insert reuses rowids 1..n.
    final repository = repo();
    feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
    await repository.subscribe(uri('a'));
    final emissions = <List<Podcast>>[];
    final sub = repository.watchSubscriptions().listen(emissions.add);
    addTearDown(sub.cancel);
    await settle();

    feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['x1', 'x2']);
    await repository.refresh(uri('a'));
    await settle();

    expect(emissions.last.single.episodes.map((e) => e.guid), ['x1', 'x2']);
    expect(_fingerprint(emissions.last), _fingerprint(await fullLoad()));
  });

  group('a refresh that changes nothing a podcast shows emits nothing', () {
    Future<int> revisionOf(String name) async =>
        (await (db.select(db.podcasts)
                  ..where((p) => p.feedUrl.equals(uri(name).toString())))
                .getSingle())
            .revision;

    /// Subscribes a and b, listens, runs [refresh] on a and returns the
    /// emissions after the listen, checking the refresh did write a's row.
    Future<List<List<Podcast>>> emissionsAround(
      Future<void> Function(DriftPodcastRepository repository) refresh,
    ) async {
      final repository = repo();
      feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
      feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1']);
      await repository.subscribe(uri('a'));
      await repository.subscribe(uri('b'));
      final emissions = <List<Podcast>>[];
      final sub = repository.watchSubscriptions().listen(emissions.add);
      addTearDown(sub.cancel);
      await settle();
      expect(emissions, hasLength(1));
      final revision = await revisionOf('a');

      await refresh(repository);
      await settle();

      expect(await revisionOf('a'), greaterThan(revision));
      expect(_fingerprint(emissions.last), _fingerprint(await fullLoad()));
      return emissions;
    }

    test('a 304', () async {
      notModified.add('https://a.example.com/feed');
      final emissions = await emissionsAround((r) => r.refresh(uri('a')));
      expect(emissions, hasLength(1));
    });

    test('a 200 with the same body', () async {
      final emissions = await emissionsAround((r) => r.refresh(uri('a')));
      expect(emissions, hasLength(1));
    });

    test('a failed fetch', () async {
      final emissions = await emissionsAround((r) async {
        feeds.remove('https://a.example.com/feed');
        await expectLater(r.refresh(uri('a')), throwsA(anything));
      });
      expect(emissions, hasLength(1));
    });

    test('a later change still emits and keeps the untouched feed\'s '
        'episodes', () async {
      final emissions = await emissionsAround((r) => r.refresh(uri('a')));
      final before = emissions.last;
      feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1', 'b2']);
      await repo().refresh(uri('b'));
      await settle();
      expect(emissions, hasLength(2));
      expect(identical(emissions.last[0].episodes, before[0].episodes), isTrue);
      expect(emissions.last[1].episodes.map((e) => e.guid), ['b1', 'b2']);
    });
  });

  test('adding a followed feed again shows the episodes as decoded now, '
      'even from the same bytes', () async {
    // The hash covers the bytes; the charset decides the text.
    var charset = 'utf-8';
    final bytes = _feedXml('Alpha', ['a1']).replaceFirst('Ep a1', 'Café');
    final repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (_) async => http.Response.bytes(
            latin1.encode(bytes),
            200,
            headers: {'content-type': 'application/rss+xml; charset=$charset'},
          ),
        ),
        userAgent: 'test',
      ),
      clock: () => now,
    );
    await repository.subscribe(uri('a'));
    final emissions = <List<Podcast>>[];
    final sub = repository.watchSubscriptions().listen(emissions.add);
    addTearDown(sub.cancel);
    await settle();
    expect(emissions.last.single.episodes.single.title, isNot('Café'));

    charset = 'iso-8859-1';
    now = now.add(const Duration(minutes: 1));
    await repository.subscribe(uri('a'));
    await settle();

    expect(emissions.last.single.episodes.single.title, 'Café');
    expect(_fingerprint(emissions.last), _fingerprint(await fullLoad()));
  });

  test(
    'a failed first fetch of a feed that came by sync emits nothing',
    () async {
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: uri('a').toString(),
              title: 'Alpha',
              type: 'episodic',
              addedAt: now,
              updatedAt: now,
              deviceId: 'remote',
            ),
          );
      final repository = repo(); // No body for a: the server answers 404.
      final emissions = <List<Podcast>>[];
      final sub = repository.watchSubscriptions().listen(emissions.add);
      addTearDown(sub.cancel);
      await settle();
      expect(emissions, hasLength(1));

      final summary = await repository.refreshAll();
      await settle();

      expect(summary.failed, 1);
      expect(await repository.watchRefreshProblem(uri('a')).first, isNotNull);
      expect(emissions, hasLength(1));
    },
  );

  /// Like the OPML import: [count] feeds, 4 at a time, each fetch takes a
  /// while.
  Future<void> subscribeMany(DriftPodcastRepository repository, int count) {
    for (var i = 0; i < count; i++) {
      feeds['https://p$i.example.com/feed'] = _feedXml('P$i', ['g1', 'g2']);
    }
    fetchDelay = const Duration(milliseconds: 15);
    var next = 0;
    return Future.wait([
      for (var w = 0; w < 4; w++)
        () async {
          while (next < count) {
            await repository.subscribe(uri('p${next++}'));
          }
        }(),
    ]);
  }

  group('listeners share the episodes they read (T4 of build-23)', () {
    test('two open listeners hold the same Episode instances, and a refresh '
        'that rewrites one feed reaches both', () async {
      final repository = repo();
      feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
      feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1']);
      await repository.subscribe(uri('a'));
      await repository.subscribe(uri('b'));
      final one = <List<Podcast>>[];
      final two = <List<Podcast>>[];
      final s1 = repository.watchSubscriptions().listen(one.add);
      addTearDown(s1.cancel);
      await settle();
      final s2 = repository.watchSubscriptions().listen(two.add);
      addTearDown(s2.cancel);
      await settle();

      for (var i = 0; i < one.last.length; i++) {
        for (var e = 0; e < one.last[i].episodes.length; e++) {
          expect(
            identical(one.last[i].episodes[e], two.last[i].episodes[e]),
            isTrue,
            reason: 'podcast $i episode $e',
          );
        }
      }

      feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a3', 'a2']);
      await repository.refresh(uri('a'));
      await settle();
      final expected = _fingerprint(await fullLoad());
      expect(_fingerprint(one.last), expected);
      expect(_fingerprint(two.last), expected);
    });

    test(
      'after every listener left, a new one reads the current data',
      () async {
        final repository = repo();
        feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
        await repository.subscribe(uri('a'));
        final first = await repository.watchSubscriptions().first;
        expect(first.single.episodes.map((e) => e.guid), ['a1', 'a2']);

        feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a3']);
        await repository.refresh(uri('a'));
        final second = await repository.watchSubscriptions().first;
        expect(second.single.episodes.map((e) => e.guid), ['a3']);
      },
    );
  });

  group('the subscriptions stream', () {
    test('subscribing 20 feeds without any batch: every emission is a '
        'consistent state and the last one is the final full load', () async {
      final repository = repo();
      final emissions = <List<Podcast>>[];
      final sub = repository.watchSubscriptions().listen(emissions.add);
      addTearDown(sub.cancel);
      await settle();

      await subscribeMany(repository, 20);
      await settle();

      final finalLoad = await fullLoad();
      expect(finalLoad, hasLength(20));
      expect(emissions.length, greaterThan(1));
      expect(_fingerprint(emissions.last), _fingerprint(finalLoad));
      var seen = 0;
      for (final emission in emissions) {
        // The feeds never change after their subscribe, so every emission is
        // the full load of the feeds it lists.
        final titles = {for (final p in emission) p.title};
        expect(
          _fingerprint(emission),
          _fingerprint([
            for (final p in finalLoad)
              if (titles.contains(p.title)) p,
          ]),
        );
        expect(emission.length, greaterThanOrEqualTo(seen));
        seen = emission.length;
      }
    });

    test(
      'a listener cancelled with a write pending gets nothing more',
      () async {
        final repository = repo();
        final emissions = <List<Podcast>>[];
        final sub = repository.watchSubscriptions().listen(emissions.add);
        await settle();
        feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1']);
        final write = repository.subscribe(uri('a'));
        await sub.cancel();
        await write;
        await settle();
        expect(emissions, hasLength(1));
      },
    );

    test('every subscribe emits at once', () async {
      final repository = repo();
      final emissions = <List<Podcast>>[];
      final sub = repository.watchSubscriptions().listen(emissions.add);
      addTearDown(sub.cancel);
      await settle();
      for (var i = 0; i < 3; i++) {
        feeds['https://p$i.example.com/feed'] = _feedXml('P$i', ['g1']);
        await repository.subscribe(uri('p$i'));
        await pumpEventQueue();
        expect(emissions, hasLength(i + 2));
        expect(emissions.last, hasLength(i + 1));
      }
    });

    test(
      'closing the database with a write in flight raises no error',
      () async {
        final repository = repo();
        final errors = <Object>[];
        await runZonedGuarded(() async {
          final sub = repository.watchSubscriptions().listen(
            (_) {},
            onError: errors.add,
          );
          addTearDown(sub.cancel);
          await settle();
          feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1']);
          final pending = repository
              .subscribe(uri('a'))
              .then((_) {}, onError: (_) {});
          await db.close();
          await pending;
          await settle();
        }, (error, _) => errors.add(error));
        expect(errors, isEmpty);
      },
    );

    test('a failing query reaches the listener as an error', () async {
      final repository = repo();
      final errors = <Object>[];
      final sub = repository.watchSubscriptions().listen(
        (_) {},
        onError: errors.add,
      );
      addTearDown(sub.cancel);
      await settle();
      await db.customStatement('DROP TABLE episode_search');
      await db.customStatement('DROP TABLE episodes');
      await db
          .into(db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: 'https://z.example.com/feed',
              title: 'Z',
              type: 'episodic',
              addedAt: now,
              updatedAt: now,
              deviceId: 'd',
            ),
          );
      await settle();
      expect(errors, isNotEmpty);
    });

    test(
      'closing the database completes the stream without an error',
      () async {
        final repository = repo();
        var done = false;
        final errors = <Object>[];
        final sub = repository.watchSubscriptions().listen(
          (_) {},
          onError: errors.add,
          onDone: () => done = true,
        );
        addTearDown(sub.cancel);
        await settle();
        await db.close();
        await settle();
        expect(done, isTrue);
        expect(errors, isEmpty);
      },
    );

    test('two listeners each equal a full load after a podcast row is '
        'rewritten the way sync and archive imports do', () async {
      final repository = repo();
      feeds['https://a.example.com/feed'] = _feedXml('Alpha', ['a1', 'a2']);
      feeds['https://b.example.com/feed'] = _feedXml('Bravo', ['b1']);
      await repository.subscribe(uri('a'));
      await repository.subscribe(uri('b'));
      final one = <List<Podcast>>[];
      final two = <List<Podcast>>[];
      final s1 = repository.watchSubscriptions().listen(one.add);
      addTearDown(s1.cancel);
      await settle();
      final s2 = repository.watchSubscriptions().listen(two.add);
      addTearDown(s2.cancel);
      await settle();

      // A rename and an unsubscribe/resubscribe, straight in the table.
      await (db.update(db.podcasts)
            ..where((p) => p.feedUrl.equals('https://a.example.com/feed')))
          .write(const PodcastsCompanion(title: Value('Zulu')));
      await settle();
      await (db.update(db.podcasts)
            ..where((p) => p.feedUrl.equals('https://b.example.com/feed')))
          .write(const PodcastsCompanion(removed: Value(true)));
      await settle();

      final expected = _fingerprint(await fullLoad());
      expect(_fingerprint(one.last), expected);
      expect(_fingerprint(two.last), expected);
      expect(one.last.map((p) => p.title), ['Zulu']);
    });
  });
}
