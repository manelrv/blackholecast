import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/new_episode.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 26, 10);

Episode _ep(String guid, DateTime? at) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  publishedAt: at,
);

Podcast _pod(String name, List<Episode> episodes) => Podcast(
  feedUrl: Uri.parse('https://example.com/$name.xml'),
  title: name,
  episodes: episodes,
);

List<String> _guids(List<NewEpisodeItem> items) => [
  for (final i in items) '${i.podcast.title}/${i.episode.guid}',
];

void main() {
  group('newEpisodes', () {
    test('every recent untouched episode of every podcast, newest first', () {
      final a = _pod('a', [
        _ep('a1', _now.subtract(const Duration(hours: 1))),
        _ep('a2', _now.subtract(const Duration(days: 3))),
      ]);
      final b = _pod('b', [_ep('b1', _now.subtract(const Duration(hours: 5)))]);
      expect(_guids(newEpisodes([a, b], const {}, _now)), [
        'a/a1',
        'b/b1',
        'a/a2',
      ]);
    });

    test('the 7-day window is inclusive; older or undated are left out', () {
      final p = _pod('p', [
        _ep('edge', _now.subtract(const Duration(days: 7))),
        _ep('old', _now.subtract(const Duration(days: 7, seconds: 1))),
        _ep('undated', null),
      ]);
      expect(_guids(newEpisodes([p], const {}, _now)), ['p/edge']);
    });

    test('played, started and archived episodes are left out', () {
      final p = _pod('p', [
        _ep('played', _now.subtract(const Duration(hours: 1))),
        _ep('started', _now.subtract(const Duration(hours: 2))),
        _ep('archived', _now.subtract(const Duration(hours: 3))),
        _ep('fresh', _now.subtract(const Duration(hours: 4))),
      ]);
      final states = {
        EpisodeRef(p.feedUrl, 'played'): const EpisodeState(played: true),
        EpisodeRef(p.feedUrl, 'started'): const EpisodeState(
          position: Duration(seconds: 5),
        ),
        EpisodeRef(p.feedUrl, 'archived'): const EpisodeState(archived: true),
      };
      expect(_guids(newEpisodes([p], states, _now)), ['p/fresh']);
    });

    test('a state of another podcast with the same GUID does not count', () {
      final a = _pod('a', [_ep('x', _now.subtract(const Duration(hours: 1)))]);
      final b = _pod('b', [_ep('x', _now.subtract(const Duration(hours: 2)))]);
      final states = {
        EpisodeRef(b.feedUrl, 'x'): const EpisodeState(played: true),
      };
      expect(_guids(newEpisodes([a, b], states, _now)), ['a/x']);
    });
  });

  group('newEpisodeDay', () {
    test('today, yesterday and earlier follow calendar days', () {
      expect(
        newEpisodeDay(DateTime(2026, 11, 26, 0, 1), _now),
        NewEpisodeDay.today,
      );
      expect(
        newEpisodeDay(DateTime(2026, 11, 25, 23, 59), _now),
        NewEpisodeDay.yesterday,
      );
      expect(
        newEpisodeDay(DateTime(2026, 11, 25), _now),
        NewEpisodeDay.yesterday,
      );
      expect(
        newEpisodeDay(DateTime(2026, 11, 24, 23, 59), _now),
        NewEpisodeDay.earlier,
      );
    });

    test('a time after now (a feed with a future date) counts as today', () {
      expect(
        newEpisodeDay(DateTime(2026, 11, 27, 9), _now),
        NewEpisodeDay.today,
      );
    });

    test('a UTC publication time is grouped by the local day', () {
      final utc = DateTime(2026, 11, 26, 0, 30).toUtc();
      expect(newEpisodeDay(utc, _now), NewEpisodeDay.today);
    });
  });
}
