import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:drift/drift.dart' show OrderingTerm, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String feedXml(String title, {String episodes = '1'}) {
  final items = [
    for (var i = 0; i < int.parse(episodes); i++)
      '<item><title>Ep $i</title><guid>g$i</guid>'
          '<enclosure url="https://cdn.example.com/$i.mp3" type="audio/mpeg"/>'
          '</item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0"><channel>'
      '<title>$title</title>$items</channel></rss>';
}

void main() {
  late Map<String, http.Response> responses;
  late List<http.BaseRequest> requests;
  late DriftPodcastRepository repository;
  late AppDatabase db;
  late DateTime now;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 3, 1, 12);
    requests = [];
    responses = {};
    final client = MockClient((request) async {
      requests.add(request);
      return responses[normalizeFeedUrl(request.url).toString()] ??
          http.Response('', 404);
    });
    repository = DriftPodcastRepository(
      db,
      FeedFetcher(client: client, userAgent: 'test'),
      clock: () => now,
    );
  });
  tearDown(() => db.close());

  http.Response xml(String title, {String episodes = '1'}) => http.Response(
    feedXml(title, episodes: episodes),
    200,
    headers: {'content-type': 'application/rss+xml; charset=utf-8'},
  );

  Future<List<String>> titles() async =>
      (await repository.watchSubscriptions().first)
          .map((p) => p.title)
          .toList();

  test(
    'watched subscriptions carry addedAt, the stored subscription time',
    () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(Uri.parse('https://a.example.com/feed'));
      final podcast = (await repository.watchSubscriptions().first).single;
      expect(podcast.addedAt, now);
    },
  );

  test('watch emits an empty list on listen', () async {
    expect(await repository.watchSubscriptions().first, isEmpty);
  });

  test('subscribe stores the podcast and returns it', () async {
    responses['https://a.example.com/feed'] = xml('Alpha');
    final podcast = await repository.subscribe(
      Uri.parse('https://a.example.com/feed'),
    );
    expect(podcast.title, 'Alpha');
    expect(await titles(), ['Alpha']);
  });

  test('re-subscribe replaces the stored podcast without duplicates', () async {
    responses['https://a.example.com/feed'] = xml('Alpha');
    await repository.subscribe(Uri.parse('https://a.example.com/feed'));
    responses['https://a.example.com/feed'] = xml('Alpha v2', episodes: '3');
    // Same feed written differently: normalization makes it the same key.
    await repository.subscribe(Uri.parse('HTTPS://A.Example.com:443/feed#x'));

    final list = await repository.watchSubscriptions().first;
    expect(list, hasLength(1));
    expect(list.single.title, 'Alpha v2');
    expect(list.single.episodes, hasLength(3));
  });

  test(
    'unsubscribe removes by normalized URL; unknown URL is a no-op',
    () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(Uri.parse('https://a.example.com/feed'));

      await repository.unsubscribe(Uri.parse('https://other.example.com/x'));
      expect(await titles(), ['Alpha']);

      await repository.unsubscribe(Uri.parse('https://A.example.com:443/feed'));
      expect(await titles(), isEmpty);
    },
  );

  test('watch emits current list on listen and after every change, '
      'ordered by title ignoring case', () async {
    responses['https://a.example.com/1'] = xml('banana');
    responses['https://a.example.com/2'] = xml('Apple');
    responses['https://a.example.com/3'] = xml('cherry');
    await repository.subscribe(Uri.parse('https://a.example.com/1'));

    final emissions = <List<String>>[];
    final sub = repository.watchSubscriptions().listen(
      (l) => emissions.add([for (final p in l) p.title]),
    );
    await pumpEventQueue();
    await repository.subscribe(Uri.parse('https://a.example.com/2'));
    await repository.subscribe(Uri.parse('https://a.example.com/3'));
    await repository.unsubscribe(Uri.parse('https://a.example.com/1'));
    await pumpEventQueue();
    await sub.cancel();

    expect(emissions, [
      ['banana'],
      ['Apple', 'banana'],
      ['Apple', 'banana', 'cherry'],
      ['Apple', 'cherry'],
    ]);
  });

  test('ordering folds case like Dart, also beyond ASCII', () async {
    responses['https://a.example.com/1'] = xml('Ângle');
    responses['https://a.example.com/2'] = xml('ábaco');
    responses['https://a.example.com/3'] = xml('banana');
    for (final n in [1, 2, 3]) {
      await repository.subscribe(Uri.parse('https://a.example.com/$n'));
    }
    expect(await titles(), ['banana', 'ábaco', 'Ângle']);
  });

  group('episodes with a download survive a refresh (S11)', () {
    final feed = Uri.parse('https://a.example.com/feed');

    Future<void> addDownload(String guid, {String state = 'downloaded'}) => db
        .into(db.downloads)
        .insert(
          DownloadsCompanion.insert(
            feedUrl: feed.toString(),
            guid: guid,
            localPath: '0123456789abcdef0123456789abcdef-00000000.mp3',
            state: state,
            createdAt: now,
          ),
        );

    Future<List<String>> guids() async => [
      for (final e
          in (await repository.watchSubscriptions().first).single.episodes)
        e.guid,
    ];

    test(
      'an episode that left the feed stays while it has a download',
      () async {
        responses[feed.toString()] = xml('Alpha', episodes: '3');
        await repository.subscribe(feed);
        await addDownload('g2');

        responses[feed.toString()] = xml('Alpha', episodes: '1');
        await repository.subscribe(feed);
        expect(await guids(), ['g0', 'g2'], reason: 'g1 had no download');
      },
    );

    test(
      'the kept episode is whole and stays after the current ones',
      () async {
        responses[feed.toString()] = xml('Alpha', episodes: '3');
        await repository.subscribe(feed);
        await addDownload('g2');
        responses[feed.toString()] = xml('Alpha', episodes: '2');
        await repository.subscribe(feed);

        final kept = (await repository.watchSubscriptions().first)
            .single
            .episodes
            .firstWhere((e) => e.guid == 'g2');
        expect(kept.title, 'Ep 2');
        expect(kept.enclosure.url.toString(), 'https://cdn.example.com/2.mp3');
        final rows = await (db.select(
          db.episodes,
        )..orderBy([(t) => OrderingTerm.asc(t.feedIndex)])).get();
        expect(rows.map((r) => r.guid), ['g0', 'g1', 'g2']);
        expect(rows.map((r) => r.feedIndex), [0, 1, 2]);
      },
    );

    test('an episode that is still in the feed takes the new data', () async {
      responses[feed.toString()] = xml('Alpha', episodes: '2');
      await repository.subscribe(feed);
      await addDownload('g1');
      responses[feed.toString()] = http.Response(
        '<?xml version="1.0"?><rss version="2.0"><channel><title>A</title>'
        '<item><title>Renamed</title><guid>g1</guid>'
        '<enclosure url="https://cdn.example.com/new.mp3" type="audio/mpeg"/>'
        '</item></channel></rss>',
        200,
        headers: {'content-type': 'application/rss+xml'},
      );
      await repository.subscribe(feed);

      final episodes =
          (await repository.watchSubscriptions().first).single.episodes;
      expect(episodes.map((e) => e.guid), ['g1']);
      expect(episodes.single.title, 'Renamed');
    });

    test('any download state keeps the episode (a retry needs it)', () async {
      responses[feed.toString()] = xml('Alpha', episodes: '2');
      await repository.subscribe(feed);
      await addDownload('g1', state: 'failed');
      responses[feed.toString()] = xml('Alpha', episodes: '1');
      await repository.subscribe(feed);
      expect(await guids(), ['g0', 'g1']);
    });

    test(
      'once the download is gone the next refresh drops the episode',
      () async {
        responses[feed.toString()] = xml('Alpha', episodes: '2');
        await repository.subscribe(feed);
        await addDownload('g1');
        responses[feed.toString()] = xml('Alpha', episodes: '1');
        await repository.subscribe(feed);
        expect(await guids(), ['g0', 'g1']);

        await db.delete(db.downloads).go();
        await repository.subscribe(feed);
        expect(await guids(), ['g0']);
      },
    );

    test('downloads of another podcast keep nothing here', () async {
      responses[feed.toString()] = xml('Alpha', episodes: '2');
      await repository.subscribe(feed);
      await db
          .into(db.downloads)
          .insert(
            DownloadsCompanion.insert(
              feedUrl: 'https://b.example.com/feed',
              guid: 'g1',
              localPath: '0123456789abcdef0123456789abcdef-00000000.mp3',
              state: 'downloaded',
              createdAt: now,
            ),
          );
      responses[feed.toString()] = xml('Alpha', episodes: '1');
      await repository.subscribe(feed);
      expect(await guids(), ['g0']);
    });

    test(
      'the kept episode does not duplicate over repeated refreshes',
      () async {
        responses[feed.toString()] = xml('Alpha', episodes: '2');
        await repository.subscribe(feed);
        await addDownload('g1');
        responses[feed.toString()] = xml('Alpha', episodes: '1');
        await repository.subscribe(feed);
        await repository.subscribe(feed);
        await repository.subscribe(feed);
        expect(await guids(), ['g0', 'g1']);
        expect(await db.select(db.episodes).get(), hasLength(2));
      },
    );
  });

  test('a write failure inside subscribe rolls back everything', () async {
    final feed = Uri.parse('https://a.example.com/feed');
    responses['https://a.example.com/feed'] = xml('Alpha', episodes: '2');
    await repository.subscribe(feed);
    await DriftEpisodeStateRepository(
      db,
      clock: () => now,
    ).savePosition(feed, 'g0', const Duration(seconds: 9));

    Future<Map<String, List<Map<String, Object?>>>> snapshot() async => {
      for (final t in ['podcasts', 'episodes', 'episode_states', 'settings'])
        t: [
          for (final r in await db.customSelect('SELECT * FROM $t').get())
            r.data,
        ],
    };
    final before = await snapshot();

    await db.customStatement(
      'CREATE TEMP TRIGGER fail_episode_insert BEFORE INSERT ON episodes '
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
    );
    now = DateTime.utc(2026, 5, 1);
    responses['https://a.example.com/feed'] = xml('Alpha v2', episodes: '3');
    await expectLater(repository.subscribe(feed), throwsA(anything));

    expect(await snapshot(), before);
  });

  test('a second listener also gets the current list first', () async {
    responses['https://a.example.com/1'] = xml('One');
    await repository.subscribe(Uri.parse('https://a.example.com/1'));
    expect(await titles(), ['One']);
    expect(await titles(), ['One']);
  });

  test('FeedFetchException propagates and leaves the list unchanged', () async {
    responses['https://a.example.com/1'] = xml('One');
    await repository.subscribe(Uri.parse('https://a.example.com/1'));

    final emissions = <int>[];
    final sub = repository.watchSubscriptions().listen(
      (l) => emissions.add(l.length),
    );
    await pumpEventQueue();

    await expectLater(
      repository.subscribe(Uri.parse('https://a.example.com/missing')),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.notFound,
        ),
      ),
    );
    // Failed re-subscribe keeps the previous copy.
    responses['https://a.example.com/1'] = http.Response('<html/>', 200);
    await expectLater(
      repository.subscribe(Uri.parse('https://a.example.com/1')),
      throwsA(isA<FeedFetchException>()),
    );
    await pumpEventQueue();
    await sub.cancel();

    expect(emissions, [1]);
    expect(await titles(), ['One']);
  });

  test('credentials are sent to the fetcher', () async {
    responses['https://a.example.com/p'] = xml('Private');
    await repository.subscribe(
      Uri.parse('https://a.example.com/p'),
      credentials: const FeedCredentials(username: 'u', password: 'p'),
    );
    expect(
      requests.single.headers['Authorization'],
      'Basic ${base64.encode(utf8.encode('u:p'))}',
    );
  });

  test('subscribed podcast keeps the requested feed URL', () async {
    responses['https://a.example.com/feed'] = xml('Alpha');
    final podcast = await repository.subscribe(
      Uri.parse('https://u:p@a.example.com/feed'),
    );
    expect(podcast.feedUrl.toString(), 'https://a.example.com/feed');
  });

  group('persistence', () {
    final feed = Uri.parse('https://a.example.com/feed');

    Future<PodcastRow> podcastRow() => db.select(db.podcasts).getSingle();
    Future<int> episodeCount() async =>
        (await db.select(db.episodes).get()).length;

    test('subscribe stamps added_at, updated_at (UTC) and device_id', () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(feed);

      final row = await podcastRow();
      expect(row.feedUrl, 'https://a.example.com/feed');
      expect(row.removed, isFalse);
      expect(row.addedAt, now);
      expect(row.updatedAt, now);
      expect(row.updatedAt.isUtc, isTrue);
      expect(row.deviceId, await db.deviceId());
    });

    test('unsubscribe is a tombstone: row and episodes stay, '
        'updated_at changes', () async {
      responses['https://a.example.com/feed'] = xml('Alpha', episodes: '2');
      await repository.subscribe(feed);
      now = DateTime.utc(2026, 3, 2);
      await repository.unsubscribe(feed);

      final row = await podcastRow();
      expect(row.removed, isTrue);
      expect(row.updatedAt, DateTime.utc(2026, 3, 2));
      expect(row.addedAt, DateTime.utc(2026, 3, 1, 12));
      expect(await episodeCount(), 2);
      expect(await titles(), isEmpty);
    });

    test('unsubscribing an already removed feed leaves updated_at', () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(feed);
      now = DateTime.utc(2026, 3, 2);
      await repository.unsubscribe(feed);
      now = DateTime.utc(2026, 3, 3);
      await repository.unsubscribe(feed);

      expect((await podcastRow()).updatedAt, DateTime.utc(2026, 3, 2));
    });

    test('unsubscribe keeps episode states', () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(feed);
      final states = DriftEpisodeStateRepository(db, clock: () => now);
      await states.savePosition(feed, 'g0', const Duration(seconds: 42));

      await repository.unsubscribe(feed);

      expect(
        (await states.get(feed, 'g0')).position,
        const Duration(seconds: 42),
      );
    });

    test('re-subscribe clears the tombstone and keeps added_at', () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(feed);
      await repository.unsubscribe(feed);
      now = DateTime.utc(2026, 4, 1);
      responses['https://a.example.com/feed'] = xml('Alpha 2');
      await repository.subscribe(feed);

      expect(await titles(), ['Alpha 2']);
      final row = await podcastRow();
      expect(row.removed, isFalse);
      expect(row.updatedAt, DateTime.utc(2026, 4, 1));
      expect(row.addedAt, DateTime.utc(2026, 3, 1, 12));
    });

    test('re-subscribe replaces the episode list', () async {
      responses['https://a.example.com/feed'] = xml('Alpha', episodes: '3');
      await repository.subscribe(feed);
      responses['https://a.example.com/feed'] = xml('Alpha', episodes: '1');
      await repository.subscribe(feed);

      expect(await episodeCount(), 1);
      final list = await repository.watchSubscriptions().first;
      expect(list.single.episodes.map((e) => e.guid), ['g0']);
    });

    test('episodes come back in feed order', () async {
      responses['https://a.example.com/feed'] = http.Response(
        '<rss version="2.0"><channel><title>T</title>'
        '<item><title>Z</title><guid>z</guid>'
        '<enclosure url="https://c.example.com/z.mp3" type="audio/mpeg"/></item>'
        '<item><title>A</title><guid>a</guid>'
        '<enclosure url="https://c.example.com/a.mp3" type="audio/mpeg"/></item>'
        '</channel></rss>',
        200,
      );
      await repository.subscribe(feed);
      final list = await repository.watchSubscriptions().first;
      expect(list.single.episodes.map((e) => e.guid), ['z', 'a']);
    });

    test('a FeedFetchException leaves every table unchanged', () async {
      responses['https://a.example.com/feed'] = xml('Alpha', episodes: '2');
      await repository.subscribe(feed);
      await repository.unsubscribe(feed);

      Future<List<Object>> snapshot() async => [
        await db.select(db.podcasts).get(),
        await db.select(db.episodes).get(),
        await db.select(db.episodeStates).get(),
        await db.select(db.settings).get(),
      ];
      final before = await snapshot();

      now = DateTime.utc(2027);
      responses['https://a.example.com/feed'] = http.Response('<html/>', 200);
      await expectLater(
        repository.subscribe(feed),
        throwsA(isA<FeedFetchException>()),
      );
      await expectLater(
        repository.subscribe(Uri.parse('https://a.example.com/none')),
        throwsA(isA<FeedFetchException>()),
      );

      expect(await snapshot(), before);
    });

    test('credentials are not stored', () async {
      responses['https://a.example.com/feed'] = xml('Alpha');
      await repository.subscribe(
        feed,
        credentials: const FeedCredentials(
          username: 'secret-user',
          password: 'secret-pass',
        ),
      );
      final dump = [
        for (final p in await db.select(db.podcasts).get()) p.toString(),
        for (final e in await db.select(db.episodes).get()) e.toString(),
        for (final s in await db.select(db.settings).get()) s.toString(),
      ].join();
      expect(dump, isNot(contains('secret')));
    });

    test('data survives reopening a database file, with every field', () async {
      final dir = await Directory.systemTemp.createTemp('bhc_repo_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

      final full = Podcast(
        feedUrl: feed,
        title: 'Full',
        author: 'Au',
        description: 'Desc',
        link: Uri.parse('https://a.example.com/'),
        imageUrl: Uri.parse('https://a.example.com/i.png'),
        language: 'en-us',
        type: PodcastType.serial,
        episodes: [
          Episode(
            guid: 'e2',
            title: 'Second',
            description: 'D',
            link: Uri.parse('https://a.example.com/e2'),
            imageUrl: Uri.parse('https://a.example.com/e2.png'),
            enclosure: Enclosure(
              url: Uri.parse('https://cdn.example.com/e2.mp3'),
              lengthBytes: 1234,
              mimeType: 'audio/mpeg',
            ),
            publishedAt: DateTime.utc(2025, 5, 6, 7, 8, 9, 123),
            duration: const Duration(minutes: 31, seconds: 2),
            season: 2,
            seasonName: 'Volume Two',
            number: 3.5,
            numberDisplay: '3½',
            type: EpisodeType.bonus,
            explicit: true,
            transcripts: [
              TranscriptRef(
                url: Uri.parse('https://a.example.com/t.vtt'),
                mimeType: 'text/vtt',
                language: 'en',
                rel: 'captions',
              ),
              TranscriptRef(
                url: Uri.parse('https://a.example.com/t.json'),
                mimeType: 'application/json',
              ),
            ],
            chapters: ChaptersRef(
              url: Uri.parse('https://a.example.com/c.json'),
              mimeType: 'application/json+chapters',
            ),
          ),
          Episode(
            guid: 'e1',
            title: 'First',
            enclosure: Enclosure(
              url: Uri.parse('https://cdn.example.com/e1.mp3'),
            ),
          ),
        ],
      );
      final fake = _FixedFetcher(full);

      final first = AppDatabase(NativeDatabase(file));
      await DriftPodcastRepository(first, fake).subscribe(feed);
      await first.close();

      final second = AppDatabase(NativeDatabase(file));
      addTearDown(second.close);
      final back = (await DriftPodcastRepository(
        second,
        fake,
      ).watchSubscriptions().first).single;

      expect(back.feedUrl, full.feedUrl);
      expect(back.title, full.title);
      expect(back.author, full.author);
      expect(back.description, full.description);
      expect(back.link, full.link);
      expect(back.imageUrl, full.imageUrl);
      expect(back.language, full.language);
      expect(back.type, full.type);
      expect(back.episodes, hasLength(2));
      for (var i = 0; i < 2; i++) {
        final a = back.episodes[i];
        final b = full.episodes[i];
        expect(a.guid, b.guid);
        expect(a.title, b.title);
        expect(a.description, b.description);
        expect(a.link, b.link);
        expect(a.imageUrl, b.imageUrl);
        expect(a.enclosure.url, b.enclosure.url);
        expect(a.enclosure.lengthBytes, b.enclosure.lengthBytes);
        expect(a.enclosure.mimeType, b.enclosure.mimeType);
        expect(a.publishedAt, b.publishedAt);
        expect(a.publishedAt?.isUtc, b.publishedAt == null ? isNull : isTrue);
        expect(a.duration, b.duration);
        expect(a.season, b.season);
        expect(a.seasonName, b.seasonName);
        expect(a.number, b.number);
        expect(a.numberDisplay, b.numberDisplay);
        expect(a.type, b.type);
        expect(a.explicit, b.explicit);
        expect(a.transcripts, hasLength(b.transcripts.length));
        for (var t = 0; t < b.transcripts.length; t++) {
          expect(a.transcripts[t].url, b.transcripts[t].url);
          expect(a.transcripts[t].mimeType, b.transcripts[t].mimeType);
          expect(a.transcripts[t].language, b.transcripts[t].language);
          expect(a.transcripts[t].rel, b.transcripts[t].rel);
        }
        expect(a.chapters?.url, b.chapters?.url);
        expect(a.chapters?.mimeType, b.chapters?.mimeType);
      }
    });
  });
}

/// Fetcher that returns one fixed podcast, to test storage of rich values
/// the XML helper above does not produce.
class _FixedFetcher extends FeedFetcher {
  _FixedFetcher(this._podcast)
    : super(
        client: MockClient((_) async => http.Response('', 500)),
        userAgent: 't',
      );

  final Podcast _podcast;

  @override
  Future<FeedFetchResult> fetch(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedValidators? validators,
    int maxEpisodes = defaultEpisodeCap,
  }) async =>
      FeedUpdated(podcast: _podcast, validators: const FeedValidators());
}
