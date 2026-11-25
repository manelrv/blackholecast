import 'dart:math';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 11, 25, 12);
final _feedA = Uri.parse('https://a.example/feed.xml');
final _feedB = Uri.parse('https://b.example/feed.xml');

Podcast _podcast(Uri feed, [String title = 'Show']) =>
    Podcast(feedUrl: feed, title: title);

SmartListEpisode _ep(
  String guid, {
  Uri? feed,
  String title = 'Episode',
  String podcastTitle = 'Show',
  int? minutes,
  Duration? duration,
  DateTime? publishedAt,
}) => SmartListEpisode(
  _podcast(feed ?? _feedA, podcastTitle),
  Episode(
    guid: guid,
    title: title,
    enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
    duration: duration ?? (minutes == null ? null : Duration(minutes: minutes)),
    publishedAt: publishedAt,
  ),
);

List<String> _guids(List<SmartListEpisode> list) => [
  for (final e in list) e.episode.guid,
];

const _all = [
  SmartListState.unplayed,
  SmartListState.inProgress,
  SmartListState.played,
];

List<String> _eval(
  SmartListDefinition d,
  List<SmartListEpisode> episodes, {
  Map<EpisodeRef, EpisodeState> states = const {},
  Set<EpisodeRef> archived = const {},
  List<EpisodeDownload> downloads = const [],
}) => _guids(
  evaluateSmartList(
    d,
    episodes: episodes,
    states: states,
    archived: archived,
    downloads: downloads,
    now: _now,
  ),
);

SmartList _list({
  String? id,
  String name = 'Morning',
  SmartListDefinition definition = const SmartListDefinition(),
}) => SmartList(
  id: id ?? '3f2504e0-4f89-41d3-9a0c-0305e82c3301',
  name: name,
  colour: SmartListColour.sky,
  definition: definition,
);

void main() {
  group('validation', () {
    test('a default list is valid', () {
      expect(_list().issues, isEmpty);
      expect(_list().isValid, isTrue);
    });

    test('id: lower-case canonical UUID only', () {
      expect(_list(id: 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11').issues, {
        SmartListIssue.id,
      });
      expect(_list(id: 'not-a-uuid').issues, {SmartListIssue.id});
      expect(_list(id: '').issues, {SmartListIssue.id});
      expect(_list(id: 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11').issues, isEmpty);
    });

    test('newSmartListId is a v4 UUID and valid', () {
      final id = newSmartListId(Random(1));
      expect(
        id,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-'
            r'[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      expect(_list(id: id).isValid, isTrue);
      expect(newSmartListId(), isNot(newSmartListId()));
    });

    test('name: 1 to 80 characters, not blank, no control characters', () {
      expect(_list(name: '').issues, {SmartListIssue.name});
      expect(_list(name: '   ').issues, {SmartListIssue.name});
      expect(_list(name: 'a\nb').issues, {SmartListIssue.name});
      expect(_list(name: 'a\u0085b').issues, {SmartListIssue.name});
      expect(_list(name: 'a' * 80).issues, isEmpty);
      expect(_list(name: 'a' * 81).issues, {SmartListIssue.name});
      // Characters, not UTF-16 units: 80 emoji pass.
      expect(_list(name: '😀' * 80).issues, isEmpty);
      expect(_list(name: '😀' * 81).issues, {SmartListIssue.name});
    });

    Set<SmartListIssue> issues(SmartListDefinition d) => d.issues;

    test('podcasts: null, or 1 to 500 syncable feed URLs', () {
      expect(issues(const SmartListDefinition(podcasts: null)), isEmpty);
      expect(issues(const SmartListDefinition(podcasts: [])), {
        SmartListIssue.podcasts,
      });
      expect(
        issues(SmartListDefinition(podcasts: ['https://a.example/f'])),
        isEmpty,
      );
      expect(
        issues(
          SmartListDefinition(
            podcasts: [for (var i = 0; i < 500; i++) 'https://a.example/$i'],
          ),
        ),
        isEmpty,
      );
      expect(
        issues(
          SmartListDefinition(
            podcasts: [for (var i = 0; i < 501; i++) 'https://a.example/$i'],
          ),
        ),
        {SmartListIssue.podcasts},
      );
      for (final bad in [
        'ftp://a.example/f',
        'https://user:pw@a.example/f',
        'https://@a.example/f',
        'https:///path',
        'https://a.example/f g',
        'https://a.example/f\u0085',
        '',
        'https://a.example/${'x' * 2048}',
      ]) {
        expect(issues(SmartListDefinition(podcasts: [bad])), {
          SmartListIssue.podcasts,
        }, reason: bad);
      }
      // Go's url.Parse keeps the raw query without checking its escapes
      // (native review R1-001), so a stray % in the query is accepted.
      expect(isSyncableFeedUrl('https://a.test/f?x=%g1&y=100%'), isTrue);
      // An @ in the path is data.
      expect(
        issues(const SmartListDefinition(podcasts: ['https://a.example/@x'])),
        isEmpty,
      );
    });

    test('podcasts: percent escapes follow Go url.Parse', () {
      for (final bad in [
        'https://a%2Fb.test/rss',
        'https://a%20b.test/rss',
        'https://a%40b.test/rss',
        'https://a.test%/rss',
        'https://a.test/f%',
        'https://a.test/f%2',
        'https://a.test/f%zz',
        'https://a.test/f#%',
      ]) {
        expect(isSyncableFeedUrl(bad), isFalse, reason: bad);
        expect(issues(SmartListDefinition(podcasts: [bad])), {
          SmartListIssue.podcasts,
        }, reason: bad);
      }
      for (final good in [
        'https://a.test/a%20b/rss',
        'https://a.test/f?x=%26%2f',
        'https://a.test:8080/%E2%82%AC',
        'https://%C3%A9.example/rss',
        'https://a%25b.test/rss',
      ]) {
        expect(isSyncableFeedUrl(good), isTrue, reason: good);
      }
    });

    test('states: 1 to 3, no repeat', () {
      expect(issues(const SmartListDefinition(states: [])), {
        SmartListIssue.states,
      });
      expect(
        issues(
          const SmartListDefinition(
            states: [SmartListState.played, SmartListState.played],
          ),
        ),
        {SmartListIssue.states},
      );
      expect(issues(const SmartListDefinition(states: _all)), isEmpty);
    });

    test('minutes: 0 to 1440, min at most max', () {
      expect(
        issues(const SmartListDefinition(minMinutes: 0, maxMinutes: 1440)),
        isEmpty,
      );
      expect(issues(const SmartListDefinition(minMinutes: -1)), {
        SmartListIssue.minutes,
      });
      expect(issues(const SmartListDefinition(maxMinutes: 1441)), {
        SmartListIssue.minutes,
      });
      expect(
        issues(const SmartListDefinition(minMinutes: 10, maxMinutes: 10)),
        isEmpty,
      );
      expect(
        issues(const SmartListDefinition(minMinutes: 11, maxMinutes: 10)),
        {SmartListIssue.minutes},
      );
    });

    test('published_within_days: 1 to 3650', () {
      expect(
        issues(const SmartListDefinition(publishedWithinDays: 1)),
        isEmpty,
      );
      expect(
        issues(const SmartListDefinition(publishedWithinDays: 3650)),
        isEmpty,
      );
      expect(issues(const SmartListDefinition(publishedWithinDays: 0)), {
        SmartListIssue.publishedWithinDays,
      });
      expect(issues(const SmartListDefinition(publishedWithinDays: 3651)), {
        SmartListIssue.publishedWithinDays,
      });
    });

    test('words: up to 20 of 1 to 40 characters, no control, not blank', () {
      expect(issues(SmartListDefinition(includeWords: ['a' * 40])), isEmpty);
      expect(issues(SmartListDefinition(includeWords: ['a' * 41])), {
        SmartListIssue.words,
      });
      expect(issues(const SmartListDefinition(excludeWords: [''])), {
        SmartListIssue.words,
      });
      expect(issues(const SmartListDefinition(excludeWords: [' '])), {
        SmartListIssue.words,
      });
      expect(issues(const SmartListDefinition(includeWords: ['a\tb'])), {
        SmartListIssue.words,
      });
      expect(
        issues(
          SmartListDefinition(
            includeWords: [for (var i = 0; i < 20; i++) 'w$i'],
          ),
        ),
        isEmpty,
      );
      expect(
        issues(
          SmartListDefinition(
            excludeWords: [for (var i = 0; i < 21; i++) 'w$i'],
          ),
        ),
        {SmartListIssue.words},
      );
    });

    test('limit: 1 to 500', () {
      expect(issues(const SmartListDefinition(limit: 1)), isEmpty);
      expect(issues(const SmartListDefinition(limit: 500)), isEmpty);
      expect(issues(const SmartListDefinition(limit: 0)), {
        SmartListIssue.limit,
      });
      expect(issues(const SmartListDefinition(limit: 501)), {
        SmartListIssue.limit,
      });
    });

    test('keep: 1 to 100, required with auto-download', () {
      expect(issues(const SmartListDefinition(keep: 100)), isEmpty);
      expect(issues(const SmartListDefinition(keep: 0)), {SmartListIssue.keep});
      expect(issues(const SmartListDefinition(keep: 101)), {
        SmartListIssue.keep,
      });
      expect(issues(const SmartListDefinition(autoDownload: true)), {
        SmartListIssue.keep,
      });
      expect(
        issues(const SmartListDefinition(autoDownload: true, keep: 3)),
        isEmpty,
      );
    });

    test('normalized: URLs normalized and unique, words trimmed', () {
      final d = const SmartListDefinition(
        podcasts: [
          'HTTPS://A.Example:443/feed.xml#x',
          'https://a.example/feed.xml',
        ],
        includeWords: [' foo ', 'foo', ''],
        excludeWords: ['bar'],
        states: [SmartListState.played, SmartListState.played],
      ).normalized();
      expect(d.podcasts, ['https://a.example/feed.xml']);
      expect(d.includeWords, ['foo']);
      expect(d.excludeWords, ['bar']);
      expect(d.states, [SmartListState.played]);
      expect(const SmartListDefinition().normalized().podcasts, isNull);
    });
  });

  group('JSON', () {
    test('round trips with all 14 keys, nulls explicit', () {
      const d = SmartListDefinition(
        podcasts: ['https://a.example/f'],
        states: _all,
        downloadedOnly: true,
        includeArchived: true,
        minMinutes: 5,
        maxMinutes: 60,
        publishedWithinDays: 7,
        includeWords: ['a'],
        excludeWords: ['b'],
        sort: SmartListSort.longest,
        limit: 10,
        autoDownload: true,
        keep: 3,
        notifyNew: true,
      );
      final json = d.toJson();
      expect(json.keys, hasLength(14));
      expect(SmartListDefinition.fromJson(json), d);
      expect(
        const SmartListDefinition().toJson(),
        containsPair('podcasts', null),
      );
      expect(const SmartListDefinition().toJson(), containsPair('limit', null));
      expect(
        SmartListDefinition.fromJson(const SmartListDefinition().toJson()),
        const SmartListDefinition(),
      );
    });

    test('unknown keys are ignored', () {
      final json = {...const SmartListDefinition().toJson(), 'future': 1};
      expect(SmartListDefinition.fromJson(json), const SmartListDefinition());
    });

    test('a missing key, a wrong type or an unknown enum is null', () {
      final base = const SmartListDefinition().toJson();
      for (final key in base.keys) {
        expect(
          SmartListDefinition.fromJson({...base}..remove(key)),
          isNull,
          reason: 'missing $key',
        );
      }
      expect(SmartListDefinition.fromJson({...base, 'sort': 'random'}), isNull);
      expect(
        SmartListDefinition.fromJson({
          ...base,
          'states': ['nope'],
        }),
        isNull,
      );
      expect(SmartListDefinition.fromJson({...base, 'limit': 'ten'}), isNull);
      expect(SmartListDefinition.fromJson('x'), isNull);
      expect(SmartListDefinition.fromJson(null), isNull);
    });

    test('colour tokens', () {
      expect(SmartListColour.values.map((c) => c.name), [
        'mist',
        'sky',
        'sage',
        'sand',
        'rose',
        'violet',
      ]);
      expect(SmartListColour.fromToken('sage'), SmartListColour.sage);
      expect(SmartListColour.fromToken('amber'), isNull);
    });
  });

  group('evaluation', () {
    final at = DateTime.utc(2026, 11, 1);

    test('the diacritics table pairs every letter', () {
      expect(
        foldForMatching('ÁRBOL Ñandú Çà Łódź ß'),
        'arbol nandu ca lodz ss',
      );
    });

    test('decomposed accents fold like precomposed ones', () {
      expect(foldForMatching('Cafe\u0301 especial'), 'cafe especial');
      expect(foldForMatching('Caf\u00e9 especial'), 'cafe especial');
      expect(foldForMatching('n\u0303andu\u0301'), 'nandu');
      final eps = [
        _ep('d', title: 'Cafe\u0301 especial'),
        _ep('p', title: 'Café especial'),
      ];
      for (final word in ['cafe especial', 'Cafe\u0301', 'Café']) {
        expect(
          _eval(SmartListDefinition(includeWords: [word]), eps),
          unorderedEquals(['d', 'p']),
          reason: word,
        );
      }
    });

    test('podcasts: null is all, a set filters by normalized URL', () {
      final eps = [_ep('a', feed: _feedA), _ep('b', feed: _feedB)];
      expect(
        _eval(const SmartListDefinition(), eps),
        unorderedEquals(['a', 'b']),
      );
      expect(
        _eval(
          const SmartListDefinition(
            podcasts: ['https://B.example:443/feed.xml'],
          ),
          eps,
        ),
        ['b'],
      );
    });

    test('states: unplayed, in progress, played', () {
      final eps = [_ep('new'), _ep('half'), _ep('done')];
      final states = {
        EpisodeRef(_feedA, 'half'): const EpisodeState(
          position: Duration(minutes: 3),
        ),
        EpisodeRef(_feedA, 'done'): const EpisodeState(played: true),
      };
      List<String> run(List<SmartListState> s) =>
          _eval(SmartListDefinition(states: s), eps, states: states)..sort();
      expect(run([SmartListState.unplayed]), ['new']);
      expect(run([SmartListState.inProgress]), ['half']);
      expect(run([SmartListState.played]), ['done']);
      expect(run(_all), ['done', 'half', 'new']);
      expect(run([SmartListState.unplayed, SmartListState.played]), [
        'done',
        'new',
      ]);
    });

    test('a played episode with a leftover position is played only', () {
      final eps = [_ep('x')];
      final states = {
        EpisodeRef(_feedA, 'x'): const EpisodeState(
          position: Duration(minutes: 1),
          played: true,
        ),
      };
      expect(
        _eval(
          const SmartListDefinition(states: [SmartListState.inProgress]),
          eps,
          states: states,
        ),
        isEmpty,
      );
    });

    test('downloaded only counts completed downloads', () {
      EpisodeDownload dl(String guid, DownloadStatus s) => EpisodeDownload(
        feedUrl: _feedA,
        guid: guid,
        status: s,
        createdAt: at,
      );
      final eps = [_ep('done'), _ep('busy'), _ep('none')];
      final downloads = [
        dl('done', DownloadStatus.downloaded),
        dl('busy', DownloadStatus.downloading),
      ];
      expect(
        _eval(
          const SmartListDefinition(downloadedOnly: true),
          eps,
          downloads: downloads,
        ),
        ['done'],
      );
      expect(
        _eval(const SmartListDefinition(), eps, downloads: downloads),
        hasLength(3),
      );
    });

    test('archived episodes only with include_archived', () {
      final eps = [_ep('a'), _ep('b')];
      final archived = {EpisodeRef(_feedA, 'a')};
      expect(_eval(const SmartListDefinition(), eps, archived: archived), [
        'b',
      ]);
      expect(
        _eval(
          const SmartListDefinition(includeArchived: true),
          eps,
          archived: archived,
        ),
        unorderedEquals(['a', 'b']),
      );
    });

    test('duration bounds are inclusive and exclude unknown lengths', () {
      final eps = [
        _ep('m9', duration: const Duration(minutes: 9, seconds: 59)),
        _ep('m10', minutes: 10),
        _ep('m30', minutes: 30),
        _ep('m30s', duration: const Duration(minutes: 30, seconds: 1)),
        _ep('unknown'),
      ];
      List<String> run({int? min, int? max}) => _eval(
        SmartListDefinition(
          minMinutes: min,
          maxMinutes: max,
          sort: SmartListSort.shortest,
        ),
        eps,
      );
      expect(run(), hasLength(5));
      expect(run(min: 10), ['m10', 'm30', 'm30s']);
      expect(run(max: 30), ['m9', 'm10', 'm30']);
      expect(run(min: 10, max: 30), ['m10', 'm30']);
      expect(run(min: 0), ['m9', 'm10', 'm30', 'm30s']);
    });

    test('published within days: inclusive boundary, undated excluded', () {
      final eps = [
        _ep('exact', publishedAt: _now.subtract(const Duration(days: 7))),
        _ep(
          'older',
          publishedAt: _now.subtract(const Duration(days: 7, seconds: 1)),
        ),
        _ep('today', publishedAt: _now),
        _ep('undated'),
      ];
      expect(_eval(const SmartListDefinition(publishedWithinDays: 7), eps), [
        'today',
        'exact',
      ]);
      expect(_eval(const SmartListDefinition(), eps), hasLength(4));
    });

    test('include words: any, case and diacritics ignored', () {
      final eps = [
        _ep('1', title: 'El Árbol del Parque'),
        _ep('2', title: 'Sin relación'),
        _ep('3', title: 'ENTREVISTA con Ana'),
      ];
      expect(
        _eval(
          const SmartListDefinition(includeWords: ['arbol', 'entrevista']),
          eps,
        )..sort(),
        ['1', '3'],
      );
      expect(_eval(const SmartListDefinition(includeWords: ['ÁRBOL']), eps), [
        '1',
      ]);
      expect(
        _eval(const SmartListDefinition(includeWords: ['xyz']), eps),
        isEmpty,
      );
    });

    test('exclude words: none may match', () {
      final eps = [
        _ep('1', title: 'Resumen semanal'),
        _ep('2', title: 'Especial Navidad'),
        _ep('3', title: 'Ñoño'),
      ];
      expect(
        _eval(
          const SmartListDefinition(excludeWords: ['NAVIDAD', 'nono']),
          eps,
        ),
        ['1'],
      );
      expect(
        _eval(
          const SmartListDefinition(
            includeWords: ['resumen', 'especial'],
            excludeWords: ['especial'],
          ),
          eps,
        ),
        ['1'],
      );
    });

    test('words match the displayed title, not the podcast prefix', () {
      final eps = [
        _ep('1', podcastTitle: 'Radio Nova', title: 'Radio Nova - Episode 5'),
      ];
      expect(
        _eval(const SmartListDefinition(includeWords: ['nova']), eps),
        isEmpty,
      );
      expect(_eval(const SmartListDefinition(includeWords: ['episode']), eps), [
        '1',
      ]);
    });

    test('HTML entities in a title are decoded before matching', () {
      final eps = [_ep('1', title: 'Caf&eacute; &amp; Co')];
      expect(
        _eval(const SmartListDefinition(includeWords: ['cafe & co']), eps),
        ['1'],
      );
    });

    test('sort newest and oldest, undated last, ties by GUID', () {
      final eps = [
        _ep('b', publishedAt: DateTime.utc(2026, 1, 2)),
        _ep('a', publishedAt: DateTime.utc(2026, 1, 2)),
        _ep('c', publishedAt: DateTime.utc(2026, 1, 3)),
        _ep('d', publishedAt: DateTime.utc(2026, 1, 1)),
        _ep('z'),
      ];
      expect(
        _eval(const SmartListDefinition(sort: SmartListSort.newest), eps),
        ['c', 'a', 'b', 'd', 'z'],
      );
      expect(
        _eval(const SmartListDefinition(sort: SmartListSort.oldest), eps),
        ['d', 'a', 'b', 'c', 'z'],
      );
    });

    test('sort shortest and longest, unknown last, ties by date then GUID', () {
      final eps = [
        _ep('x', minutes: 20, publishedAt: DateTime.utc(2026, 1, 1)),
        _ep('y', minutes: 20, publishedAt: DateTime.utc(2026, 1, 5)),
        _ep('w', minutes: 20, publishedAt: DateTime.utc(2026, 1, 5)),
        _ep('s', minutes: 5),
        _ep('l', minutes: 90),
        _ep('u'),
      ];
      expect(
        _eval(const SmartListDefinition(sort: SmartListSort.shortest), eps),
        ['s', 'w', 'y', 'x', 'l', 'u'],
      );
      expect(
        _eval(const SmartListDefinition(sort: SmartListSort.longest), eps),
        ['l', 'w', 'y', 'x', 's', 'u'],
      );
    });

    test('equal GUIDs in two feeds order by feed URL', () {
      final eps = [_ep('g', feed: _feedB), _ep('g', feed: _feedA)];
      final out = evaluateSmartList(
        const SmartListDefinition(),
        episodes: eps,
        now: _now,
      );
      expect([for (final e in out) e.podcast.feedUrl], [_feedA, _feedB]);
    });

    test('limit applies after sort', () {
      final eps = [
        for (var i = 0; i < 5; i++)
          _ep('e$i', publishedAt: DateTime.utc(2026, 1, 1 + i)),
      ];
      expect(_eval(const SmartListDefinition(limit: 2), eps), ['e4', 'e3']);
      expect(_eval(const SmartListDefinition(limit: 5), eps), hasLength(5));
      expect(_eval(const SmartListDefinition(limit: 9), eps), hasLength(5));
    });

    test('no episodes, no result', () {
      expect(_eval(const SmartListDefinition(), const []), isEmpty);
    });
  });
}
