import 'dart:collection';

import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/library_view.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

Episode _ep(String guid, {DateTime? at}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  publishedAt: at,
);

Podcast _pod(
  String title, {
  List<Episode> episodes = const [],
  DateTime? addedAt,
}) => Podcast(
  feedUrl: Uri.parse('https://example.com/$title.xml'),
  title: title,
  addedAt: addedAt,
  episodes: episodes,
);

/// An episode list that counts the episodes handed out by its iterators.
class _CountingEpisodes extends ListBase<Episode> {
  _CountingEpisodes(this._episodes, this.counter);

  final List<Episode> _episodes;
  final List<int> counter;

  @override
  int get length => _episodes.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  Episode operator [](int index) {
    counter[0]++;
    return _episodes[index];
  }

  @override
  void operator []=(int index, Episode value) =>
      throw UnsupportedError('read only');
}

List<String> _titles(List<Podcast> p) => [for (final x in p) x.title];

void main() {
  group('latestEpisode', () {
    test('newest episode first, undated podcasts last, ties by title', () {
      final podcasts = [
        _pod('Undated', episodes: [_ep('a')]),
        _pod('Old', episodes: [_ep('a', at: DateTime.utc(2026, 1, 1))]),
        _pod('Empty'),
        _pod(
          'New',
          episodes: [
            _ep('a', at: DateTime.utc(2025, 1, 1)),
            _ep('b', at: DateTime.utc(2026, 11, 1)),
            _ep('c'),
          ],
        ),
        _pod('Tie B', episodes: [_ep('a', at: DateTime.utc(2026, 5, 5))]),
        _pod('Tie A', episodes: [_ep('a', at: DateTime.utc(2026, 5, 5))]),
      ];
      expect(_titles(sortPodcasts(podcasts, PodcastSort.latestEpisode)), [
        'New',
        'Tie A',
        'Tie B',
        'Old',
        'Empty',
        'Undated',
      ]);
    });
  });

  group('aToZ', () {
    test('ignores case and accents; ties keep a stable title order', () {
      final podcasts = [
        _pod('zeta'),
        _pod('Émile'),
        _pod('Eco'),
        _pod('Álvaro'),
        _pod('beta'),
      ];
      expect(_titles(sortPodcasts(podcasts, PodcastSort.aToZ)), [
        'Álvaro',
        'beta',
        'Eco',
        'Émile',
        'zeta',
      ]);
    });
  });

  group('mostUnplayed', () {
    test('counts unplayed, not archived; played and archived do not count', () {
      final a = _pod('A', episodes: [_ep('1'), _ep('2'), _ep('3')]);
      final b = _pod('B', episodes: [_ep('1'), _ep('2')]);
      final c = _pod('C', episodes: [_ep('1'), _ep('2')]);
      final states = {
        EpisodeRef(a.feedUrl, '1'): const EpisodeState(played: true),
        EpisodeRef(a.feedUrl, '2'): const EpisodeState(archived: true),
        // Started but not finished still counts as unplayed.
        EpisodeRef(b.feedUrl, '1'): const EpisodeState(
          position: Duration(minutes: 3),
        ),
      };
      expect(unplayedEpisodes(a, states), 1);
      expect(unplayedEpisodes(b, states), 2);
      expect(
        _titles(
          sortPodcasts([a, c, b], PodcastSort.mostUnplayed, states: states),
        ),
        ['B', 'C', 'A'],
      );
    });
  });

  group('recentlyAdded', () {
    test('newest subscription first, unknown last, ties by title', () {
      final podcasts = [
        _pod('Unknown'),
        _pod('Old', addedAt: DateTime.utc(2025, 1, 1)),
        _pod('Z', addedAt: DateTime.utc(2026, 3, 3)),
        _pod('A', addedAt: DateTime.utc(2026, 3, 3)),
      ];
      expect(_titles(sortPodcasts(podcasts, PodcastSort.recentlyAdded)), [
        'A',
        'Z',
        'Old',
        'Unknown',
      ]);
    });
  });

  group('mostListened', () {
    test(
      'longest listening first; none (absent or zero) last, ties by title',
      () {
        final a = _pod('A');
        final b = _pod('B');
        final c = _pod('C');
        final d = _pod('D');
        final e = _pod('E');
        final listened = {
          b.feedUrl: const Duration(hours: 2),
          c.feedUrl: const Duration(hours: 5),
          d.feedUrl: Duration.zero,
          e.feedUrl: const Duration(hours: 2),
        };
        expect(
          _titles(
            sortPodcasts(
              [a, b, c, d, e],
              PodcastSort.mostListened,
              listened: listened,
            ),
          ),
          ['C', 'B', 'E', 'A', 'D'],
        );
      },
    );
  });

  test('sorting does not change the input list', () {
    final input = [_pod('b'), _pod('a')];
    sortPodcasts(input, PodcastSort.aToZ);
    expect(_titles(input), ['b', 'a']);
  });

  group('foldForSearch', () {
    test('folds decomposed accents like precomposed ones', () {
      expect(foldForSearch('E\u0301co\u0301la'), 'ecola');
      expect(foldForSearch('N\u0303andu\u0301'), foldForSearch('Ñandú'));
      expect(foldForSearch('Ñandú'), 'nandu');
    });
  });

  group('searchPodcasts', () {
    final podcasts = [
      _pod('Nadie Sabe Nada'),
      _pod('Megalomanía'),
      _pod('Ñandú'),
    ];

    test('matches a part of the title, ignoring case and accents', () {
      expect(_titles(searchPodcasts(podcasts, 'MEGALOMANIA')), ['Megalomanía']);
      expect(_titles(searchPodcasts(podcasts, 'sabe')), ['Nadie Sabe Nada']);
      expect(_titles(searchPodcasts(podcasts, 'nandu')), ['Ñandú']);
      expect(_titles(searchPodcasts(podcasts, 'megalomanía')), ['Megalomanía']);
    });

    test('a blank query keeps everything; no match gives an empty list', () {
      expect(searchPodcasts(podcasts, '  '), hasLength(3));
      expect(searchPodcasts(podcasts, 'zzz'), isEmpty);
    });
  });

  group('the view to show', () {
    test('All comes before Folders', () {
      expect(LibraryView.values, [LibraryView.all, LibraryView.folders]);
    });

    test('no choice: Folders with a folder, All without', () {
      const none = LibraryPreferences();
      expect(none.viewFor(hasFolders: true), LibraryView.folders);
      expect(none.viewFor(hasFolders: false), LibraryView.all);
    });

    test('a stored choice wins either way', () {
      const all = LibraryPreferences(view: LibraryView.all);
      const folders = LibraryPreferences(view: LibraryView.folders);
      expect(all.viewFor(hasFolders: true), LibraryView.all);
      expect(folders.viewFor(hasFolders: false), LibraryView.folders);
    });
  });

  group('stored values', () {
    test('parse reads names, anything else is null (no choice)', () {
      expect(LibraryView.parse('all'), LibraryView.all);
      expect(LibraryView.parse('folders'), LibraryView.folders);
      expect(LibraryView.parse(null), isNull);
      expect(LibraryView.parse('x'), isNull);
      expect(PodcastSort.parse('mostListened'), PodcastSort.mostListened);
      expect(PodcastSort.parse(null), PodcastSort.latestEpisode);
      expect(PodcastSort.parse('x'), PodcastSort.latestEpisode);
    });
  });

  group('cost of a sort', () {
    const podcastCount = 200;
    const episodeCount = 2000;

    /// 200 podcasts of 2,000 episodes; [reads] counts every episode read.
    List<Podcast> big(List<int> reads) => [
      for (var i = 0; i < podcastCount; i++)
        Podcast(
          feedUrl: Uri.parse('https://example.com/p$i.xml'),
          title: 'Podcast ${i % 40}',
          episodes: _CountingEpisodes([
            for (var e = 0; e < episodeCount; e++)
              _ep('g$e', at: DateTime.utc(2020).add(Duration(hours: i + e))),
          ], reads),
        ),
    ];

    test('reads the episodes of each podcast once for a sort value', () {
      for (final sort in [
        PodcastSort.latestEpisode,
        PodcastSort.mostUnplayed,
      ]) {
        final reads = [0];
        final podcasts = big(reads);
        sortPodcasts(podcasts, sort);
        expect(
          reads[0],
          lessThanOrEqualTo(podcastCount * episodeCount),
          reason: '$sort',
        );
      }
    });

    test('the order and the unplayed counts do not change', () {
      final reads = [0];
      final podcasts = big(reads);
      final states = {
        EpisodeRef(podcasts[3].feedUrl, 'g0'): const EpisodeState(played: true),
        EpisodeRef(podcasts[3].feedUrl, 'g1'): const EpisodeState(
          archived: true,
        ),
        EpisodeRef(podcasts[3].feedUrl, 'g2'): const EpisodeState(
          position: Duration(seconds: 5),
        ),
      };
      expect(unplayedEpisodes(podcasts[3], states), episodeCount - 2);
      final latest = sortPodcasts(podcasts, PodcastSort.latestEpisode);
      expect(latest.first.feedUrl, podcasts.last.feedUrl);
      final unplayed = sortPodcasts(
        podcasts,
        PodcastSort.mostUnplayed,
        states: states,
      );
      expect(unplayed.last.feedUrl, podcasts[3].feedUrl);
      // The rest tie on the count: by title, then as stored.
      expect(unplayed.first.title, 'Podcast 0');
    });
  });
}
