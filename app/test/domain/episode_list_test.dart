import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

Episode _ep(String guid, {String? title, DateTime? at, Duration? length}) =>
    Episode(
      guid: guid,
      title: title ?? guid,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
      publishedAt: at,
      duration: length,
    );

EpisodeDownload _dl(String guid, DownloadStatus status, {int bytes = 0}) =>
    EpisodeDownload(
      feedUrl: Uri.parse('https://example.com/p.xml'),
      guid: guid,
      status: status,
      bytes: bytes,
      createdAt: DateTime.utc(2026),
    );

List<String> _guids(Iterable<Episode> e) => [for (final x in e) x.guid];

void main() {
  group('displayEpisodeTitle', () {
    test('decodes entities, also before comparing the prefix', () {
      expect(
        displayEpisodeTitle('Show', 'Caf&eacute; &amp; t&eacute;'),
        'Café & té',
      );
      expect(
        displayEpisodeTitle(
          'El hijo de Satan&aacute;s',
          'El hijo de Satanás 7 - &iquest;Qu&eacute;?',
        ),
        '7 - ¿Qué?',
      );
    });

    test('strips the podcast name and the separator after it', () {
      expect(
        displayEpisodeTitle(
          'El hijo del aprendiz de Satanás',
          'El hijo del aprendiz de Satanás 758 - Esencia.',
        ),
        '758 - Esencia.',
      );
      expect(displayEpisodeTitle('Show', 'Show - 12 Topic'), '12 Topic');
      expect(displayEpisodeTitle('Show', 'Show: Topic'), 'Topic');
      expect(displayEpisodeTitle('Show', 'Show | Topic'), 'Topic');
      expect(displayEpisodeTitle('Show', 'Show # 5'), '5');
      expect(displayEpisodeTitle('Show', 'Show – Topic'), 'Topic');
      expect(displayEpisodeTitle('Show', 'Show · Topic'), 'Topic');
      expect(displayEpisodeTitle('Show', 'Show   -  Topic'), 'Topic');
    });

    test('ignores case', () {
      expect(displayEpisodeTitle('Show', 'SHOW - Topic'), 'Topic');
      expect(displayEpisodeTitle('SHOW', 'show 7 Topic'), '7 Topic');
    });

    test('keeps a title without the prefix', () {
      expect(displayEpisodeTitle('Show', 'Another thing'), 'Another thing');
      expect(displayEpisodeTitle('Show', 'A Show - Topic'), 'A Show - Topic');
    });

    test('keeps a title that is the podcast title', () {
      expect(displayEpisodeTitle('Show', 'Show'), 'Show');
      expect(displayEpisodeTitle('Show', 'show'), 'show');
    });

    test('never returns an empty title', () {
      expect(displayEpisodeTitle('Show', 'Show - '), 'Show - ');
      expect(displayEpisodeTitle('Show', 'Show -:|'), 'Show -:|');
      expect(displayEpisodeTitle('Show', ''), '');
      expect(displayEpisodeTitle('', 'Topic'), 'Topic');
    });

    test('does not cut a longer word that starts with the name', () {
      expect(displayEpisodeTitle('Show', 'Shower tips'), 'Shower tips');
    });
  });

  group('episodeFilter', () {
    const fresh = EpisodeState();
    const started = EpisodeState(position: Duration(minutes: 3));
    const played = EpisodeState(played: true);
    const archived = EpisodeState(archived: true);
    final done = _dl('a', DownloadStatus.downloaded);

    test('unplayed: not played and not archived', () {
      expect(episodeFilter(EpisodeFilter.unplayed, fresh, null), isTrue);
      expect(episodeFilter(EpisodeFilter.unplayed, started, null), isTrue);
      expect(episodeFilter(EpisodeFilter.unplayed, played, null), isFalse);
      expect(episodeFilter(EpisodeFilter.unplayed, archived, null), isFalse);
    });

    test('in progress: started, not played, not archived', () {
      expect(episodeFilter(EpisodeFilter.inProgress, fresh, null), isFalse);
      expect(episodeFilter(EpisodeFilter.inProgress, started, null), isTrue);
      expect(
        episodeFilter(
          EpisodeFilter.inProgress,
          const EpisodeState(played: true, position: Duration(seconds: 5)),
          null,
        ),
        isFalse,
      );
      expect(
        episodeFilter(
          EpisodeFilter.inProgress,
          const EpisodeState(archived: true, position: Duration(seconds: 5)),
          null,
        ),
        isFalse,
      );
    });

    test('downloaded: only a completed download', () {
      expect(episodeFilter(EpisodeFilter.downloaded, fresh, done), isTrue);
      expect(episodeFilter(EpisodeFilter.downloaded, played, done), isTrue);
      expect(episodeFilter(EpisodeFilter.downloaded, fresh, null), isFalse);
      expect(
        episodeFilter(
          EpisodeFilter.downloaded,
          fresh,
          _dl('a', DownloadStatus.downloading),
        ),
        isFalse,
      );
      expect(
        episodeFilter(
          EpisodeFilter.downloaded,
          fresh,
          _dl('a', DownloadStatus.failed),
        ),
        isFalse,
      );
      expect(episodeFilter(EpisodeFilter.downloaded, archived, done), isFalse);
    });

    test('all: everything but archived', () {
      expect(episodeFilter(EpisodeFilter.all, played, null), isTrue);
      expect(episodeFilter(EpisodeFilter.all, archived, null), isFalse);
    });

    test('filterEpisodes keeps the order and reads states and downloads', () {
      final eps = [_ep('a'), _ep('b'), _ep('c'), _ep('d')];
      final states = {
        'a': const EpisodeState(played: true),
        'b': const EpisodeState(position: Duration(minutes: 1)),
        'd': const EpisodeState(archived: true),
      };
      final downloads = {'c': _dl('c', DownloadStatus.downloaded)};
      List<String> run(EpisodeFilter f) =>
          _guids(filterEpisodes(eps, f, states: states, downloads: downloads));
      expect(run(EpisodeFilter.unplayed), ['b', 'c']);
      expect(run(EpisodeFilter.inProgress), ['b']);
      expect(run(EpisodeFilter.downloaded), ['c']);
      expect(run(EpisodeFilter.all), ['a', 'b', 'c']);
    });

    test('unplayedCount counts what the Unplayed tab lists', () {
      final eps = [_ep('a'), _ep('b'), _ep('c')];
      expect(
        unplayedCount(eps, {
          'a': const EpisodeState(played: true),
          'c': const EpisodeState(archived: true),
        }),
        1,
      );
    });
  });

  group('sortEpisodesBy', () {
    final eps = [
      _ep('mid', at: DateTime.utc(2024, 2)),
      _ep('undated'),
      _ep('old', at: DateTime.utc(2024, 1)),
      _ep('new', at: DateTime.utc(2024, 3)),
    ];

    test('newest first, undated last', () {
      expect(
        _guids(sortEpisodesBy(eps, PodcastType.episodic, EpisodeSort.newest)),
        ['new', 'mid', 'old', 'undated'],
      );
    });

    test('oldest first, undated last', () {
      expect(
        _guids(sortEpisodesBy(eps, PodcastType.episodic, EpisodeSort.oldest)),
        ['old', 'mid', 'new', 'undated'],
      );
    });

    test('longest and shortest first, unknown length after the known', () {
      final byLength = [
        _ep('unknown-new', at: DateTime.utc(2024, 5)),
        _ep('ten', length: const Duration(minutes: 10)),
        _ep('sixty', length: const Duration(minutes: 60)),
        _ep('unknown-old', at: DateTime.utc(2024, 1)),
        _ep('thirty', length: const Duration(minutes: 30)),
      ];
      expect(
        _guids(
          sortEpisodesBy(byLength, PodcastType.episodic, EpisodeSort.longest),
        ),
        ['sixty', 'thirty', 'ten', 'unknown-new', 'unknown-old'],
      );
      expect(
        _guids(
          sortEpisodesBy(byLength, PodcastType.episodic, EpisodeSort.shortest),
        ),
        ['ten', 'thirty', 'sixty', 'unknown-new', 'unknown-old'],
      );
    });

    test('equal lengths: newest date first, then feed order', () {
      const l = Duration(minutes: 5);
      final tied = [
        _ep('a', length: l),
        _ep('b', length: l, at: DateTime.utc(2024, 1)),
        _ep('c', length: l, at: DateTime.utc(2024, 2)),
        _ep('d', length: l),
      ];
      for (final sort in [EpisodeSort.longest, EpisodeSort.shortest]) {
        expect(_guids(sortEpisodesBy(tied, PodcastType.episodic, sort)), [
          'c',
          'b',
          'a',
          'd',
        ], reason: sort.name);
      }
    });

    test('no choice keeps the podcast order (serial: by number)', () {
      final serial = [
        Episode(
          guid: 'two',
          title: 'two',
          number: 2,
          enclosure: Enclosure(url: Uri.parse('https://x.test/2.mp3')),
        ),
        Episode(
          guid: 'one',
          title: 'one',
          number: 1,
          enclosure: Enclosure(url: Uri.parse('https://x.test/1.mp3')),
        ),
      ];
      expect(_guids(sortEpisodesBy(serial, PodcastType.serial, null)), [
        'one',
        'two',
      ]);
      expect(defaultEpisodeSort(PodcastType.serial), EpisodeSort.oldest);
      expect(defaultEpisodeSort(PodcastType.episodic), EpisodeSort.newest);
    });

    test('ties keep feed order and the input is not modified', () {
      final same = DateTime.utc(2024);
      final tied = [_ep('x', at: same), _ep('y', at: same)];
      expect(
        _guids(sortEpisodesBy(tied, PodcastType.episodic, EpisodeSort.oldest)),
        ['x', 'y'],
      );
      expect(_guids(tied), ['x', 'y']);
    });
  });

  group('searchEpisodes', () {
    final eps = [
      _ep('a', title: 'Black Holes 101'),
      _ep('b', title: 'Cooking'),
      _ep('c', title: 'holes in cheese'),
    ];

    test('ignores accents, also decomposed ones', () {
      final accented = [
        _ep('a', title: 'La escóbula de la brújula'),
        _ep('b', title: 'La escobula de la brujula'),
        _ep('c', title: 'Esco\u0301bula'),
        _ep('d', title: 'Other'),
      ];
      expect(_guids(searchEpisodes(accented, 'escobula')), ['a', 'b', 'c']);
      expect(_guids(searchEpisodes(accented, 'brújula')), ['a', 'b']);
      expect(_guids(searchEpisodes(accented, 'ESCÓBULA')), ['a', 'b', 'c']);
    });

    test('matches the title, ignoring case', () {
      expect(_guids(searchEpisodes(eps, 'HOLES')), ['a', 'c']);
    });

    test('trims the query; an empty one keeps everything', () {
      expect(_guids(searchEpisodes(eps, '  cook ')), ['b']);
      expect(_guids(searchEpisodes(eps, '')), ['a', 'b', 'c']);
      expect(_guids(searchEpisodes(eps, '   ')), ['a', 'b', 'c']);
    });

    test('no match gives an empty list', () {
      expect(searchEpisodes(eps, 'zzz'), isEmpty);
    });
  });

  test('downloadedTotals counts only completed downloads', () {
    final t = downloadedTotals([
      _dl('a', DownloadStatus.downloaded, bytes: 100),
      _dl('b', DownloadStatus.downloaded, bytes: 50),
      _dl('c', DownloadStatus.downloading, bytes: 999),
      _dl('d', DownloadStatus.failed, bytes: 7),
    ]);
    expect(t.count, 2);
    expect(t.bytes, 150);
  });
}
