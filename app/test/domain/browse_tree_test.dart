import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:flutter_test/flutter_test.dart';

const strings = BrowseStrings(
  upNext: 'Up Next',
  continueListening: 'Continue listening',
  library: 'Library',
  lists: 'Lists',
  episodeCount: _count,
);

String _count(int n) => '$n episodes';

Episode ep(
  String guid, {
  String? title,
  DateTime? at,
  Duration? duration,
  Uri? image,
}) => Episode(
  guid: guid,
  title: title ?? 'Title $guid',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3')),
  publishedAt: at,
  duration: duration,
  imageUrl: image,
);

Podcast pod(String name, List<Episode> episodes, {Uri? feed, Uri? image}) =>
    Podcast(
      feedUrl: feed ?? Uri.parse('https://$name.test/feed'),
      title: name,
      imageUrl: image,
      episodes: episodes,
    );

DateTime day(int n) => DateTime.utc(2026, 1, n);

BrowseTree treeOf({
  List<Podcast> subscriptions = const [],
  List<QueueEntry> queue = const [],
  List<StartedEpisode> started = const [],
  Map<EpisodeRef, EpisodeState> states = const {},
  List<BrowseList> lists = const [],
  (Podcast, Episode)? nowPlaying,
}) => BrowseTree(
  BrowseData(
    subscriptions: subscriptions,
    queue: queue,
    started: started,
    states: states,
    smartLists: lists,
    nowPlaying: nowPlaying,
  ),
  strings,
);

List<String> ids(List<BrowseItem>? items) => [for (final i in items!) i.id];

void main() {
  group('root', () {
    test('four browsable tabs in order, with localized titles', () {
      final items = treeOf().children(browseRootId)!;
      expect(
        [for (final i in items) i.title],
        ['Up Next', 'Continue listening', 'Library', 'Lists'],
      );
      expect(items.every((i) => !i.playable), isTrue);
      expect(ids(items), [
        'tab:up_next',
        'tab:continue',
        'tab:library',
        'tab:lists',
      ]);
    });

    test('an unknown parent has no children', () {
      expect(treeOf().children('nope'), isNull);
      expect(treeOf().children('podcast:0000'), isNull);
    });
  });

  group('Up Next', () {
    test('the playing episode first, then the queue without repeating it', () {
      final a = pod('a', [ep('1'), ep('2'), ep('3')]);
      final tree = treeOf(
        subscriptions: [a],
        queue: [
          QueueEntry(podcast: a, episode: a.episodes[1]),
          QueueEntry(podcast: a, episode: a.episodes[2]),
        ],
        nowPlaying: (a, a.episodes[1]),
      );
      final items = tree.children('tab:up_next')!;
      expect([for (final i in items) i.title], ['Title 2', 'Title 3']);
      expect(items.every((i) => i.playable), isTrue);
    });

    test('empty without a queue or a playing episode', () {
      expect(treeOf().children('tab:up_next'), isEmpty);
    });

    test('at most 100 items', () {
      final a = pod('a', [for (var i = 0; i < 150; i++) ep('e$i')]);
      final tree = treeOf(
        subscriptions: [a],
        queue: [for (final e in a.episodes) QueueEntry(podcast: a, episode: e)],
      );
      expect(tree.children('tab:up_next'), hasLength(browseNodeLimit));
    });
  });

  group('Continue listening', () {
    test('started episodes of subscribed podcasts, most recent first', () {
      final a = pod('a', [ep('1'), ep('2')]);
      final gone = pod('gone', [ep('9')]);
      final tree = treeOf(
        subscriptions: [a],
        started: [
          StartedEpisode(
            EpisodeRef(gone.feedUrl, '9'),
            const Duration(minutes: 1),
          ),
          StartedEpisode(
            EpisodeRef(a.feedUrl, '2'),
            const Duration(minutes: 5),
          ),
          StartedEpisode(
            EpisodeRef(a.feedUrl, '1'),
            const Duration(minutes: 2),
          ),
        ],
        states: {
          EpisodeRef(a.feedUrl, '2'): const EpisodeState(
            position: Duration(minutes: 5),
          ),
        },
      );
      expect(
        [for (final i in tree.children('tab:continue')!) i.title],
        ['Title 2', 'Title 1'],
      );
    });
  });

  group('Library', () {
    test('podcasts by title, each browsable, with an episode count', () {
      final tree = treeOf(
        subscriptions: [
          pod('beta', [ep('1')]),
          pod('Alpha', [ep('1'), ep('2')]),
        ],
      );
      final items = tree.children('tab:library')!;
      expect([for (final i in items) i.title], ['Alpha', 'beta']);
      expect(items.first.subtitle, '2 episodes');
      expect(items.every((i) => !i.playable), isTrue);
    });

    test('at most 100 podcasts', () {
      final tree = treeOf(
        subscriptions: [
          for (var i = 0; i < 120; i++) pod('p$i', [ep('1')]),
        ],
      );
      expect(tree.children('tab:library'), hasLength(browseNodeLimit));
    });

    test(
      'a podcast lists its newest 50, unplayed first, archived left out',
      () {
        final episodes = [
          for (var i = 1; i <= 60; i++) ep('e$i', at: day(i % 28 + 1)),
          ep('old-played', at: day(1)),
          ep('archived', at: day(30)),
        ];
        final p = pod('a', episodes);
        final tree = treeOf(
          subscriptions: [p],
          states: {
            EpisodeRef(p.feedUrl, 'e60'): const EpisodeState(played: true),
            EpisodeRef(p.feedUrl, 'archived'): const EpisodeState(
              archived: true,
            ),
          },
        );
        final key = browseFeedKey(p.feedUrl);
        final items = tree.children('podcast:$key')!;
        expect(items, hasLength(browsePodcastEpisodeLimit));
        expect(items.every((i) => i.playable), isTrue);
        expect(ids(items), isNot(contains(contains('archived'))));
        // e60 is played: it sorts after every unplayed episode.
        final order = [for (final i in items) i.title];
        expect(order.contains('Title e60'), isFalse);
      },
    );

    test('unplayed come before played, each newest first', () {
      final p = pod('a', [
        ep('old', at: day(1)),
        ep('new', at: day(9)),
        ep('played-new', at: day(20)),
        ep('mid', at: day(5)),
      ]);
      final tree = treeOf(
        subscriptions: [p],
        states: {
          EpisodeRef(p.feedUrl, 'played-new'): const EpisodeState(played: true),
        },
      );
      final items = tree.children('podcast:${browseFeedKey(p.feedUrl)}')!;
      expect(
        [for (final i in items) i.title],
        ['Title new', 'Title mid', 'Title old', 'Title played-new'],
      );
    });
  });

  group('Lists', () {
    SmartList list(String id, String name) => SmartList(
      id: id,
      name: name,
      colour: SmartListColour.sky,
      definition: const SmartListDefinition(),
    );

    test('lists by name, each browsable with its episode count', () {
      final p = pod('a', [ep('1'), ep('2')]);
      final tree = treeOf(
        subscriptions: [p],
        lists: [
          BrowseList(list('11111111-1111-4111-8111-111111111111', 'Zed'), [
            SmartListEpisode(p, p.episodes[0]),
          ]),
          BrowseList(list('22222222-2222-4222-8222-222222222222', 'Alef'), [
            SmartListEpisode(p, p.episodes[0]),
            SmartListEpisode(p, p.episodes[1]),
          ]),
        ],
      );
      final items = tree.children('tab:lists')!;
      expect([for (final i in items) i.title], ['Alef', 'Zed']);
      expect(items.first.subtitle, '2 episodes');
      expect(items.first.playable, isFalse);
      final inside = tree.children(items.first.id)!;
      expect([for (final i in inside) i.title], ['Title 1', 'Title 2']);
    });

    test('a list node has at most 100 episodes', () {
      final p = pod('a', [for (var i = 0; i < 150; i++) ep('e$i')]);
      final tree = treeOf(
        subscriptions: [p],
        lists: [
          BrowseList(list('11111111-1111-4111-8111-111111111111', 'Big'), [
            for (final e in p.episodes) SmartListEpisode(p, e),
          ]),
        ],
      );
      expect(
        tree.children('list:11111111-1111-4111-8111-111111111111'),
        hasLength(browseNodeLimit),
      );
    });
  });

  group('episode items', () {
    test('title, podcast, duration, art and completion status', () {
      final p = pod('Show', [
        ep('n', duration: const Duration(minutes: 10)),
        ep('half', duration: const Duration(minutes: 10)),
        ep('done'),
      ], image: Uri.parse('https://x.test/cover.png'));
      final tree = treeOf(
        subscriptions: [p],
        states: {
          EpisodeRef(p.feedUrl, 'half'): const EpisodeState(
            position: Duration(minutes: 5),
          ),
          EpisodeRef(p.feedUrl, 'done'): const EpisodeState(played: true),
        },
        queue: [for (final e in p.episodes) QueueEntry(podcast: p, episode: e)],
      );
      final items = {for (final i in tree.children('tab:up_next')!) i.title: i};
      final fresh = items['Title n']!;
      expect(fresh.playable, isTrue);
      expect(fresh.subtitle, 'Show');
      expect(fresh.duration, const Duration(minutes: 10));
      expect(fresh.artUri, Uri.parse('https://x.test/cover.png'));
      expect(fresh.playbackStatus, browseNotPlayed);
      expect(fresh.completion, isNull);
      final half = items['Title half']!;
      expect(half.playbackStatus, browsePartiallyPlayed);
      expect(half.completion, 0.5);
      final done = items['Title done']!;
      expect(done.playbackStatus, browseCompleted);
      expect(done.completion, 1.0);
    });

    test('the episode image wins over the cover', () {
      final p = pod('a', [
        ep('1', image: Uri.parse('https://x.test/e.png')),
      ], image: Uri.parse('https://x.test/c.png'));
      final tree = treeOf(
        subscriptions: [p],
        queue: [QueueEntry(podcast: p, episode: p.episodes.first)],
      );
      expect(
        tree.children('tab:up_next')!.single.artUri,
        Uri.parse('https://x.test/e.png'),
      );
    });

    test('art the car cannot load or that carries a login is dropped', () {
      for (final bad in [
        Uri.parse('file:///data/cover.png'),
        Uri.parse('https://user:secret@x.test/c.png'),
        Uri.parse('ftp://x.test/c.png'),
      ]) {
        expect(browseArtUri(bad), isNull, reason: '$bad');
      }
      expect(browseArtUri(null), isNull);
      for (final secret in [
        'https://x.test/c.png?token=abc',
        'https://x.test/c.png?TOKEN=abc',
        'https://x.test/c.png?api_key=abc',
        'https://x.test/c.png?auth=1',
        'https://x.test/c.png?client_secret=1',
        'https://x.test/c.png?sig=1',
        'https://x.test/c.png?Signature=1',
        'https://x.test/c.png?password=1',
        'https://x.test/c.png?pass=1',
        'https://x.test/c.png?user=1',
        'https://x.test/c.png?uid=1',
        'https://x.test/c.png?id_token=1',
        'https://x.test/c.png?X-Amz-Signature=1',
        'https://x.test/c.png?x-amz-credential=1',
        'https://x.test/c.png?AWSAccessKeyId=1',
        'https://x.test/c.png?Key-Pair-Id=1',
        'https://x.test/c.png?Policy=1',
        'https://x.test/c.png?GoogleAccessId=1',
        'https://x.test/c.png?X-Goog-Signature=1',
        'https://x.test/c.png?size=200&key=abc',
      ]) {
        expect(browseArtUri(Uri.parse(secret)), isNull, reason: secret);
      }
      expect(
        browseArtUri(Uri.parse('https://x.test/c.png?keyword=a&w=1')),
        isNotNull,
      );
      expect(
        browseArtUri(Uri.parse('https://x.test/c.png?size=200')),
        Uri.parse('https://x.test/c.png?size=200'),
      );
    });
  });

  group('media ids', () {
    test('an episode id is opaque and resolves through the library', () {
      final guids = [
        'plain',
        'a:b',
        'with space/and?query=1&x=y#frag',
        'ñandú ☃',
        '%41%',
        '',
        'episode:podcast:tab:',
        'https://x.test/ep/1?token=SECRET',
      ];
      final p = pod('a', [for (final g in guids) ep(g)]);
      final tree = treeOf(subscriptions: [p]);
      final ids = <String>{};
      for (final guid in guids) {
        final id = browseEpisodeId(p.feedUrl, guid);
        expect(parseBrowseId(id), isA<BrowseEpisodeRef>(), reason: guid);
        expect(id, matches(RegExp(r'^episode:[0-9a-f]{24}:[0-9a-f]{24}$')));
        expect(ids.add(id), isTrue, reason: 'distinct: $guid');
        expect(tree.resolve(id)?.$2.guid, guid, reason: guid);
      }
    });

    test('a token in a guid never reaches an id', () {
      final feed = Uri.parse('https://x.test/feed');
      final guid = 'https://x.test/ep/1?token=SECRET&sig=abc';
      final p = pod('a', [ep(guid)]);
      final tree = treeOf(subscriptions: [p]);
      final ids = [
        browseEpisodeId(p.feedUrl, guid),
        for (final i in tree.children('podcast:${browseFeedKey(feed)}') ?? [])
          i.id,
      ];
      expect(ids, isNotEmpty);
      for (final id in ids) {
        expect(id, isNot(contains('SECRET')));
        expect(id, isNot(contains('token')));
        expect(id, isNot(contains('x.test')));
      }
    });

    test('an id of an unknown or stale episode resolves to nothing', () {
      final p = pod('a', [ep('1')]);
      final tree = treeOf(subscriptions: [p]);
      final stale = browseEpisodeId(p.feedUrl, 'gone');
      expect(tree.resolve(stale), isNull);
      expect(tree.item(stale), isNull);
      expect(tree.firstOf(stale), isNull);
      expect(tree.resolve('episode:${'0' * 24}:${'0' * 24}'), isNull);
    });

    test('ids never carry the feed URL, its login or its token', () {
      final feed = Uri.parse('https://user:pw@x.test/feed?token=SECRET');
      for (final id in [browseEpisodeId(feed, 'g'), browsePodcastId(feed)]) {
        expect(id, isNot(contains('SECRET')));
        expect(id, isNot(contains('pw')));
        expect(id, isNot(contains('x.test')));
        expect(id, isNot(contains('http')));
      }
    });

    test('the feed key ignores case, default port and login', () {
      expect(
        browseFeedKey(Uri.parse('HTTPS://X.test:443/feed')),
        browseFeedKey(Uri.parse('https://x.test/feed')),
      );
      expect(
        browseFeedKey(Uri.parse('https://x.test/a')),
        isNot(browseFeedKey(Uri.parse('https://x.test/b'))),
      );
    });

    test('parses the fixed nodes and rejects malformed ids', () {
      expect(parseBrowseId('root'), isA<BrowseRootRef>());
      expect(
        (parseBrowseId('tab:library') as BrowseTabRef).tab,
        BrowseTab.library,
      );
      expect(
        parseBrowseId(browsePodcastId(Uri.parse('https://x.test/f'))),
        isA<BrowsePodcastRef>(),
      );
      expect(parseBrowseId('list:abc'), isA<BrowseListRef>());
      for (final bad in [
        '',
        'tab:nope',
        'episode:onlykey',
        'episode:${'0' * 24}:%ZZ',
        'episode:${'0' * 24}:plain',
        'list:%ZZ',
        'episode:abc:guid',
        'https://x.test/e.mp3',
        'podcast:',
      ]) {
        expect(parseBrowseId(bad), isNull, reason: bad);
      }
    });

    test('getting an episode by id finds it in the library or the queue', () {
      final p = pod('a', [ep('1')]);
      final other = pod('q', [ep('z')]);
      final tree = treeOf(
        subscriptions: [p],
        queue: [QueueEntry(podcast: other, episode: other.episodes.first)],
      );
      final found = tree.resolve(browseEpisodeId(p.feedUrl, '1'));
      expect(found?.$1.feedUrl, p.feedUrl);
      expect(found?.$2.guid, '1');
      expect(tree.resolve(browseEpisodeId(other.feedUrl, 'z')), isNotNull);
      expect(tree.resolve(browseEpisodeId(p.feedUrl, 'missing')), isNull);
      expect(tree.item(browseEpisodeId(p.feedUrl, '1'))?.title, 'Title 1');
      expect(tree.item('tab:library')?.title, 'Library');
      expect(tree.item('episode:bad'), isNull);
    });
  });

  group('search', () {
    final alpha = pod('Árbol Radio', [
      ep('1', title: 'Cómo plantar un árbol', at: day(3)),
      ep('2', title: 'Compost basics', at: day(2)),
    ]);
    final beta = pod('Beta Cast', [
      ep('3', title: 'Beta launch', at: day(5)),
      ep('4', title: 'Plantar ideas', at: day(4)),
    ]);
    final tree = treeOf(subscriptions: [alpha, beta]);

    test('matches podcast and episode titles, ignoring case and accents', () {
      final items = tree.search('ARBOL');
      expect(
        [for (final i in items) i.title],
        ['Árbol Radio', 'Cómo plantar un árbol'],
      );
      expect(items.first.playable, isFalse);
      expect(items.last.playable, isTrue);
    });

    test('every word must match', () {
      expect(
        [for (final i in tree.search('plantar arbol')) i.title],
        ['Cómo plantar un árbol'],
      );
      expect(tree.search('plantar zzz'), isEmpty);
    });

    test('the best match: an exact title, then a podcast, then newest', () {
      expect(tree.bestMatch('beta launch')?.$2.guid, '3');
      // A podcast name plays that podcast's first listed episode.
      expect(tree.bestMatch('beta cast')?.$1.title, 'Beta Cast');
      expect(tree.bestMatch('beta cast')?.$2.guid, '3');
      expect(tree.bestMatch('plantar')?.$2.guid, '4');
      expect(tree.bestMatch('nothing like it'), isNull);
    });

    test('a blank query matches nothing', () {
      expect(tree.search('   '), isEmpty);
      expect(tree.bestMatch(''), isNull);
    });

    test('at most 100 results', () {
      final big = treeOf(
        subscriptions: [
          pod('x', [for (var i = 0; i < 150; i++) ep('e$i')]),
        ],
      );
      expect(big.search('title'), hasLength(browseNodeLimit));
    });
  });
}
