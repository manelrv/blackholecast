import 'dart:async';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_bookmark_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_search_service.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_search_repository.dart';

/// T1 of `odd/tasks/unified-search.md` (S3, S7): grouped, ranked results.
void main() {
  late AppDatabase db;
  late DriftPodcastRepository podcasts;
  late DriftBookmarkRepository bookmarks;
  late FakeSearchRepository directory;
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

  Future<void> seed(
    String host,
    String title,
    List<(String guid, String title, String notes, DateTime? date)> episodes, {
    String? author,
  }) async {
    feeds['https://$host/feed'] =
        '<?xml version="1.0"?><rss version="2.0" '
        'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>'
        '<title>$title</title>'
        '${author == null ? '' : '<itunes:author>$author</itunes:author>'}'
        '${[for (final (g, t, n, d) in episodes) '<item><title>$t</title><guid>$g</guid>'
              '${d == null ? '' : '<pubDate>${rfc(d)}</pubDate>'}'
              '<description><![CDATA[$n]]></description>'
              '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/></item>'].join()}'
        '</channel></rss>';
    await podcasts.subscribe(Uri.parse('https://$host/feed'));
  }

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
    bookmarks = DriftBookmarkRepository(db);
    directory = FakeSearchRepository();
    service = DriftSearchService(db, directory);
  });
  tearDown(() => db.close());

  Future<SearchResults> local(String q, {int? limit = 5}) =>
      service.search(q, limitPerGroup: limit, includeDirectory: false).last;

  List<String> titles(SearchHits<EpisodeHit> hits) => [
    for (final h in hits.items) h.episode.title,
  ];

  group('episodes', () {
    test('accents and case are ignored, both ways', () async {
      await seed('a.test', 'Show', [
        ('g1', 'La Canción del verano', 'x', null),
        ('g2', 'Arbol', 'x', null),
      ]);
      expect(titles((await local('cancion')).episodes), [
        'La Canción del verano',
      ]);
      expect(titles((await local('CANCIÓN')).episodes), [
        'La Canción del verano',
      ]);
      expect(titles((await local('árbol')).episodes), ['Arbol']);
    });

    test(
      'a word only in the notes finds the episode, below a title match',
      () async {
        await seed('a.test', 'Show', [
          ('n', 'Otro tema', '<p>Hablamos de física cuántica</p>', null),
          ('t', 'Física para todos', 'nada', null),
        ]);
        final r = await local('fisica');
        expect(titles(r.episodes), ['Física para todos', 'Otro tema']);
        expect([for (final h in r.episodes.items) h.inTitle], [true, false]);
      },
    );

    test('a title match ranks above a notes-only match even when the notes '
        'repeat the word', () async {
      await seed('a.test', 'Show', [
        ('n', 'Charla', 'luna luna luna luna luna luna', null),
        ('t', 'Una luna', 'texto largo sin nada que ver con el tema', null),
      ]);
      expect(titles((await local('luna')).episodes), ['Una luna', 'Charla']);
    });

    test(
      'an exact title ranks above a title that merely contains the words',
      () async {
        await seed('a.test', 'Show', [
          ('c', 'Historia de Roma', 'x', null),
          ('e', 'Roma', 'x', null),
          ('p', 'Romanos y más', 'x', null),
        ]);
        expect(titles((await local('roma')).episodes), [
          'Roma',
          'Romanos y más',
          'Historia de Roma',
        ]);
      },
    );

    test(
      'the last word matches as a prefix, the others as whole words',
      () async {
        await seed('a.test', 'Show', [
          ('g1', 'Cambio climático hoy', 'x', null),
          ('g2', 'Cambio de rumbo', 'x', null),
        ]);
        expect(titles((await local('cambio clim')).episodes), [
          'Cambio climático hoy',
        ]);
        expect(await local('cambi clima').then((r) => r.episodes.total), 0);
      },
    );

    test('every word must match (AND), in any order', () async {
      await seed('a.test', 'Show', [
        ('g1', 'Rojo y azul', 'x', null),
        ('g2', 'Solo rojo', 'x', null),
      ]);
      expect(titles((await local('azul rojo')).episodes), ['Rojo y azul']);
    });

    test('quotes and FTS syntax characters never throw', () async {
      await seed('a.test', 'Show', [('g1', 'Rock and roll', 'x', null)]);
      for (final q in [
        '"',
        '""',
        '"rock',
        "rock'",
        'rock*',
        '*',
        'rock AND',
        'NOT',
        'OR roll',
        'ro(ck',
        ')',
        'title:rock',
        'rock -roll',
        '^rock',
        'rock NEAR roll',
        'a:b:c',
        '"rock" "roll"',
        r'\',
        '%_',
        ';--',
      ]) {
        final r = await local(q);
        expect(r.episodes.total >= 0, isTrue, reason: q);
      }
      expect(titles((await local('"rock" roll"')).episodes), ['Rock and roll']);
      expect(titles((await local('rock-and')).episodes), ['Rock and roll']);
    });

    test('a query without letters or digits finds nothing', () async {
      await seed('a.test', 'Show', [('g1', 'Uno', 'x', null)]);
      final r = await local('***');
      expect(r.episodes.items, isEmpty);
      expect(r.podcasts.items, isEmpty);
      expect(r.bookmarks.items, isEmpty);
    });

    test('at equal relevance the newer episode comes first', () async {
      await seed('a.test', 'Show', [
        ('old', 'Misma charla', 'igual', DateTime.utc(2025, 1, 1)),
        ('new', 'Misma charla', 'igual', DateTime.utc(2026, 1, 1)),
        ('none', 'Misma charla', 'igual', null),
      ]);
      final r = await local('misma charla');
      expect(
        [for (final h in r.episodes.items) h.episode.guid],
        ['new', 'old', 'none'],
      );
    });

    test('at equal relevance a started episode comes first, a played one '
        'does not', () async {
      await seed('a.test', 'Show', [
        ('old', 'Misma charla', 'igual', DateTime.utc(2025, 1, 1)),
        ('new', 'Misma charla', 'igual', DateTime.utc(2026, 1, 1)),
        ('done', 'Misma charla', 'igual', DateTime.utc(2026, 6, 1)),
      ]);
      Future<void> state(String guid, int ms, bool played) => db
          .into(db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: 'https://a.test/feed',
              guid: guid,
              positionMs: Value(ms),
              played: Value(played),
              updatedAt: DateTime.utc(2026),
              deviceId: 'd',
            ),
          );
      await state('old', 1000, false);
      await state('done', 1000, true);
      final r = await local('misma charla');
      expect(
        [for (final h in r.episodes.items) h.episode.guid],
        ['old', 'done', 'new'],
      );
      expect(
        [for (final h in r.episodes.items) h.started],
        [true, false, false],
      );
    });

    test('relevance wins over novelty: a better match older still comes '
        'first', () async {
      await seed('a.test', 'Show', [
        ('new', 'Charla sobre la vida y otras cosas', 'x', DateTime.utc(2026)),
        ('old', 'Vida', 'x', DateTime.utc(2020)),
      ]);
      expect(
        [for (final h in (await local('vida')).episodes.items) h.episode.guid],
        ['old', 'new'],
      );
    });

    test('an unsubscribed podcast never appears', () async {
      await seed('a.test', 'Show', [('g1', 'Fantasma', 'x', null)]);
      await podcasts.unsubscribe(Uri.parse('https://a.test/feed'));
      final r = await local('fantasma');
      expect(r.episodes.items, isEmpty);
      expect(r.podcasts.items, isEmpty);
    });

    test('each hit carries its podcast', () async {
      await seed('a.test', 'Mi Show', [('g1', 'Uno', 'x', null)]);
      final hit = (await local('uno')).episodes.items.single;
      expect(hit.podcast.title, 'Mi Show');
      expect(hit.podcast.feedUrl, Uri.parse('https://a.test/feed'));
      expect(hit.episode.guid, 'g1');
    });
  });

  group('your podcasts', () {
    test('match title and author, accents and case ignored', () async {
      await seed('a.test', 'Radio Ambulante', [], author: 'Daniel Alarcón');
      await seed('b.test', 'Otro', [], author: 'Nadie');
      expect(
        [for (final p in (await local('AMBULANTE')).podcasts.items) p.title],
        ['Radio Ambulante'],
      );
      expect(
        [for (final p in (await local('alarcon')).podcasts.items) p.title],
        ['Radio Ambulante'],
      );
      expect((await local('zzz')).podcasts.items, isEmpty);
    });

    test('a title match ranks above an author-only match, and a title that '
        'starts with the query above one that contains it', () async {
      await seed('a.test', 'Historias', [], author: 'Ana Radio');
      await seed('b.test', 'La Radio', []);
      await seed('c.test', 'Radio Uno', []);
      expect(
        [for (final p in (await local('radio')).podcasts.items) p.title],
        ['Radio Uno', 'La Radio', 'Historias'],
      );
    });
  });

  group('your bookmarks', () {
    test('match the note, accents and case ignored, newest first', () async {
      await seed('a.test', 'Show', [('g1', 'Uno', 'x', null)]);
      final a = await bookmarks.add(
        feedUrl: 'https://a.test/feed',
        guid: 'g1',
        positionMs: 1000,
        note: 'Receta de CANCIÓN',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = await bookmarks.add(
        feedUrl: 'https://a.test/feed',
        guid: 'g1',
        positionMs: 2000,
        note: 'otra cancion',
      );
      await bookmarks.add(
        feedUrl: 'https://a.test/feed',
        guid: 'g1',
        positionMs: 3000,
        note: 'nada',
      );
      final r = await local('cancion');
      expect([for (final h in r.bookmarks.items) h.bookmark.id], [b.id, a.id]);
      expect(r.bookmarks.items.first.episodeTitle, 'Uno');
      expect(r.bookmarks.items.first.podcastTitle, 'Show');
    });

    test('a deleted bookmark never appears', () async {
      final a = await bookmarks.add(
        feedUrl: 'https://a.test/feed',
        guid: 'g1',
        positionMs: 1000,
        note: 'borrar',
      );
      await bookmarks.delete(a.id);
      expect((await local('borrar')).bookmarks.items, isEmpty);
    });

    test(
      'a bookmark of an episode this device does not store still shows',
      () async {
        await bookmarks.add(
          feedUrl: 'https://z.test/feed',
          guid: 'g1',
          positionMs: 1000,
          note: 'huérfano',
        );
        final hit = (await local('huerfano')).bookmarks.items.single;
        expect(hit.episodeTitle, isNull);
        expect(hit.podcastTitle, isNull);
      },
    );
  });

  group('groups and limits', () {
    test('a limit caps each group and total keeps the real count', () async {
      await seed('a.test', 'Charla uno', [
        for (var i = 0; i < 8; i++) ('g$i', 'Charla $i', 'x', null),
      ]);
      await seed('b.test', 'Charla dos', []);
      final r = await local('charla', limit: 3);
      expect(r.episodes.items, hasLength(3));
      expect(r.episodes.total, 8);
      expect(r.podcasts.items, hasLength(2));
      expect(r.podcasts.total, 2);
      final one = await local('charla', limit: 1);
      expect(one.podcasts.items, hasLength(1));
      expect(one.podcasts.total, 2);
    });

    test('no limit returns everything', () async {
      await seed('a.test', 'Show', [
        for (var i = 0; i < 12; i++) ('g$i', 'Charla $i', 'x', null),
      ]);
      final r = await local('charla', limit: null);
      expect(r.episodes.items, hasLength(12));
      expect(r.episodes.total, 12);
    });

    test('the default limit is 5', () async {
      await seed('a.test', 'Show', [
        for (var i = 0; i < 7; i++) ('g$i', 'Charla $i', 'x', null),
      ]);
      final r = await service.search('charla', includeDirectory: false).last;
      expect(r.episodes.items, hasLength(5));
      expect(r.episodes.total, 7);
    });

    test('an empty query gives empty results and asks nobody', () async {
      await seed('a.test', 'Show', [('g1', 'Uno', 'x', null)]);
      final r = await service.search('   ').last;
      expect(r.podcasts.items, isEmpty);
      expect(r.episodes.items, isEmpty);
      expect(r.bookmarks.items, isEmpty);
      expect(r.discover.items, isEmpty);
      expect(r.link, isNull);
      expect(r.directory, DirectoryStatus.idle);
      expect(directory.queries, isEmpty);
    });
  });

  group('links', () {
    test('a URL produces only the Link group and never searches', () async {
      await seed('a.test', 'a.test', [('g1', 'a.test', 'x', null)]);
      for (final text in [
        'https://a.test/feed',
        'a.test/feed',
        '  https://ivoox.com/x_sq_f1123_1.html ',
      ]) {
        final r = await service.search(text).last;
        expect(r.link, isNotNull, reason: text);
        expect(r.podcasts.items, isEmpty);
        expect(r.episodes.items, isEmpty);
        expect(r.bookmarks.items, isEmpty);
        expect(r.discover.items, isEmpty);
        expect(r.directory, DirectoryStatus.idle);
      }
      expect(directory.queries, isEmpty);
      expect(
        (await service.search('a.test/feed').last).link,
        Uri.parse('https://a.test/feed'),
      );
      expect(
        (await service.search('http://a.test/f').last).link,
        Uri.parse('http://a.test/f'),
      );
    });

    test('plain text has no Link group', () async {
      expect((await service.search('hola mundo').last).link, isNull);
    });
  });

  group('discover', () {
    test(
      'local groups come first, without waiting for the directory',
      () async {
        await seed('a.test', 'Show', [('g1', 'Uno', 'x', null)]);
        final gate = Completer<void>();
        directory
          ..gate = gate.future
          ..results = [resultOf('Uno remoto')];
        final emitted = <SearchResults>[];
        final done = Completer<void>();
        final sub = service
            .search('uno')
            .listen(emitted.add, onDone: done.complete);
        addTearDown(sub.cancel);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        // The quick local groups, then the same plus the transcripts; both
        // while the directory is still loading.
        expect(emitted, hasLength(2));
        expect(titles(emitted.first.episodes), ['Uno']);
        expect(emitted.first.directory, DirectoryStatus.loading);
        expect(emitted.first.discover.items, isEmpty);
        expect(emitted.last.directory, DirectoryStatus.loading);
        expect(emitted.last.transcriptsPending, isFalse);
        gate.complete();
        await done.future;
        expect(emitted, hasLength(3));
        expect(emitted.last.directory, DirectoryStatus.ready);
        expect(
          [for (final r in emitted.last.discover.items) r.title],
          ['Uno remoto'],
        );
        expect(titles(emitted.last.episodes), ['Uno']);
        expect(directory.queries, ['uno']);
      },
    );

    test('an offline directory error leaves the local groups intact', () async {
      await seed('a.test', 'Uno show', [('g1', 'Uno', 'x', null)]);
      directory.error = const SearchException(
        SearchErrorKind.network,
        'offline',
      );
      final all = await service.search('uno').toList();
      final last = all.last;
      expect(last.directory, DirectoryStatus.failed);
      expect(last.directoryError, SearchErrorKind.network);
      expect(last.discover.items, isEmpty);
      expect(titles(last.episodes), ['Uno']);
      expect([for (final p in last.podcasts.items) p.title], ['Uno show']);
    });

    test('any other directory failure is reported the same way', () async {
      directory.error = StateError('boom');
      final last = (await service.search('uno').toList()).last;
      expect(last.directory, DirectoryStatus.failed);
      expect(last.directoryError, SearchErrorKind.network);
    });

    test('the directory limit follows the group limit', () async {
      var asked = <int>[];
      final probe = _LimitProbe(asked);
      final s = DriftSearchService(db, probe);
      await s.search('uno', limitPerGroup: 4).toList();
      await s.search('uno', limitPerGroup: null).toList();
      asked = probe.limits;
      // The panel shows a few, but See all needs the real count (R3-003).
      expect(asked, [20, 20]);
    });

    test('includeDirectory false never calls the directory', () async {
      final all = await service.search('uno', includeDirectory: false).toList();
      // The quick groups, then the transcripts.
      expect(all, hasLength(2));
      expect(all.map((r) => r.directory), everyElement(DirectoryStatus.idle));
      expect(directory.queries, isEmpty);
    });

    test('discover results are capped by the limit', () async {
      directory.results = [for (var i = 0; i < 9; i++) resultOf('Uno $i')];
      final last =
          (await service.search('uno', limitPerGroup: 3).toList()).last;
      expect(last.discover.items, hasLength(3));
      expect(last.discover.total, 9);
    });
  });

  group('privacy and query rules', () {
    test('a URL that does not parse never reaches the directory', () async {
      await seed('a.test', 'Token show', [('g1', 'token', 'x', null)]);
      for (final text in [
        'https://a.test:port/feed?token=SECRET',
        'http://a.test:x/rss?key=abc',
        'www.a.test:x/feed?token=SECRET',
      ]) {
        final all = await service.search(text).toList();
        expect(all.last.link, isNull, reason: text);
        expect(all.last.directory, DirectoryStatus.idle, reason: text);
      }
      expect(directory.queries, isEmpty);
    });

    test('a title word after the eighth still counts as a title match', () {
      expect(
        titleTier('one two three four five six seven eight nine target', [
          'target',
        ]),
        1,
      );
    });

    test('a one-letter last word is not a prefix term', () {
      expect(ftsMatchQuery('a'), '"a"');
      expect(ftsMatchQuery('uno b'), '"uno" "b"');
      expect(ftsMatchQuery('ab'), '"ab"*');
      expect(ftsMatchQuery('uno cl'), '"uno" "cl"*');
    });
  });
  test('other mistyped private feed URLs stay local too', () async {
    for (final text in [
      'https:/probe.test/rss?token=DEMO',
      'probe.test/rss?token=DEMO trailing',
      'see feeds.example.org/x?key=1',
    ]) {
      expect(
        (await service.search(text).last).directory,
        DirectoryStatus.idle,
        reason: text,
      );
    }
    expect(directory.queries, isEmpty);
    await service.search('mr.robot temporada').last;
    expect(directory.queries, ['mr.robot temporada']);
  });

  test('a started episode wins a tie even past the candidate cutoff', () async {
    await seed('a.test', 'Show', [
      for (var i = 0; i <= 500; i++) ('g$i', 'Signal', 'same', null),
    ]);
    final shown = {
      for (final h in (await local('signal', limit: 500)).episodes.items)
        h.episode.guid,
    };
    final omitted = [
      for (var i = 0; i <= 500; i++)
        if (!shown.contains('g$i')) 'g$i',
    ].single;
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: 'https://a.test/feed',
            guid: omitted,
            positionMs: const Value(1000),
            updatedAt: DateTime.utc(2026),
            deviceId: 'd',
          ),
        );
    expect(
      (await local('signal', limit: 500)).episodes.items.first.episode.guid,
      omitted,
    );
  });
}

class _LimitProbe implements SearchRepository {
  _LimitProbe(this.limits);

  final List<int> limits;

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) async {
    limits.add(limit);
    return const [];
  }
}
