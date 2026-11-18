import 'package:blackholecast/domain/episode_order.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

Episode _episode(
  String guid, {
  DateTime? publishedAt,
  int? season,
  double? number,
}) {
  return Episode(
    guid: guid,
    title: guid,
    enclosure: Enclosure(url: Uri.parse('https://example.com/$guid.mp3')),
    publishedAt: publishedAt,
    season: season,
    number: number,
  );
}

List<String> _guids(List<Episode> episodes) =>
    episodes.map((e) => e.guid).toList();

void main() {
  group('episodic podcast', () {
    test('newest first, undated episodes last in feed order', () {
      final episodes = [
        _episode('undated-a'),
        _episode('old', publishedAt: DateTime.utc(2026, 1, 1)),
        _episode('new', publishedAt: DateTime.utc(2026, 3, 1)),
        _episode('undated-b'),
        _episode('mid', publishedAt: DateTime.utc(2026, 2, 1)),
      ];

      expect(_guids(sortEpisodes(episodes, PodcastType.episodic)), [
        'new',
        'mid',
        'old',
        'undated-a',
        'undated-b',
      ]);
    });

    test('same date keeps feed order', () {
      final day = DateTime.utc(2026, 5, 5);
      final episodes = [
        _episode('first', publishedAt: day),
        _episode('second', publishedAt: day),
        _episode('third', publishedAt: day),
      ];

      expect(_guids(sortEpisodes(episodes, PodcastType.episodic)), [
        'first',
        'second',
        'third',
      ]);
    });

    test('ignores season and episode numbers', () {
      final episodes = [
        _episode(
          's1e1',
          season: 1,
          number: 1,
          publishedAt: DateTime.utc(2026, 1, 1),
        ),
        _episode(
          's1e2',
          season: 1,
          number: 2,
          publishedAt: DateTime.utc(2026, 2, 1),
        ),
      ];

      expect(_guids(sortEpisodes(episodes, PodcastType.episodic)), [
        's1e2',
        's1e1',
      ]);
    });
  });

  group('serial podcast', () {
    test('season then episode number ascending', () {
      final episodes = [
        _episode('s2e1', season: 2, number: 1),
        _episode('s1e2', season: 1, number: 2),
        _episode('s1e10', season: 1, number: 10),
        _episode('s1e1', season: 1, number: 1),
        _episode('s1e1.5', season: 1, number: 1.5),
      ];

      expect(_guids(sortEpisodes(episodes, PodcastType.serial)), [
        's1e1',
        's1e1.5',
        's1e2',
        's1e10',
        's2e1',
      ]);
    });

    test('episodes without season come before the first season', () {
      final episodes = [
        _episode('s1e1', season: 1, number: 1),
        _episode('no-season-e1', number: 1),
      ];

      expect(_guids(sortEpisodes(episodes, PodcastType.serial)), [
        'no-season-e1',
        's1e1',
      ]);
    });

    test(
      'unnumbered episodes follow numbered ones of their season, oldest first',
      () {
        final episodes = [
          _episode(
            'bonus-late',
            season: 1,
            publishedAt: DateTime.utc(2026, 4, 1),
          ),
          _episode('s1e1', season: 1, number: 1),
          _episode('bonus-undated', season: 1),
          _episode(
            'bonus-early',
            season: 1,
            publishedAt: DateTime.utc(2026, 3, 1),
          ),
          _episode('s2e1', season: 2, number: 1),
        ];

        expect(_guids(sortEpisodes(episodes, PodcastType.serial)), [
          's1e1',
          'bonus-early',
          'bonus-late',
          'bonus-undated',
          's2e1',
        ]);
      },
    );
  });

  test('does not modify the input list', () {
    final episodes = [
      _episode('old', publishedAt: DateTime.utc(2026, 1, 1)),
      _episode('new', publishedAt: DateTime.utc(2026, 2, 1)),
    ];

    sortEpisodes(episodes, PodcastType.episodic);

    expect(_guids(episodes), ['old', 'new']);
  });
}
