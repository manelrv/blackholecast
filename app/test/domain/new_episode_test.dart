import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/new_episode.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 11, 24, 12);

Episode _ep(String guid, DateTime? at) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  publishedAt: at,
);

Podcast _pod(List<Episode> episodes) => Podcast(
  feedUrl: Uri.parse('https://example.com/p.xml'),
  title: 'P',
  episodes: episodes,
);

void main() {
  test('a recent untouched newest episode is new', () {
    final p = _pod([_ep('a', _now.subtract(const Duration(days: 1)))]);
    expect(hasNewEpisode(p, const {}, _now), isTrue);
  });

  test('exactly 7 days old is still new; one second more is not', () {
    final edge = _pod([_ep('a', _now.subtract(const Duration(days: 7)))]);
    final past = _pod([
      _ep('a', _now.subtract(const Duration(days: 7, seconds: 1))),
    ]);
    expect(hasNewEpisode(edge, const {}, _now), isTrue);
    expect(hasNewEpisode(past, const {}, _now), isFalse);
  });

  test('played, started or archived newest episode is not new', () {
    final p = _pod([_ep('a', _now.subtract(const Duration(hours: 2)))]);
    for (final state in const [
      EpisodeState(played: true),
      EpisodeState(position: Duration(seconds: 5)),
      EpisodeState(archived: true),
    ]) {
      expect(hasNewEpisode(p, {'a': state}, _now), isFalse, reason: '$state');
    }
  });

  test('only the newest episode counts, wherever it is in the list', () {
    final p = _pod([
      _ep('old', _now.subtract(const Duration(days: 2))),
      _ep('newest', _now.subtract(const Duration(hours: 1))),
    ]);
    expect(
      hasNewEpisode(p, {'newest': const EpisodeState(played: true)}, _now),
      isFalse,
    );
    expect(
      hasNewEpisode(p, {'old': const EpisodeState(played: true)}, _now),
      isTrue,
    );
  });

  test('no episodes, or none with a date, is not new', () {
    expect(hasNewEpisode(_pod(const []), const {}, _now), isFalse);
    expect(hasNewEpisode(_pod([_ep('a', null)]), const {}, _now), isFalse);
  });

  test('remainingParts splits hours and minutes, rounding down', () {
    expect(remainingParts(const Duration(minutes: 116)), (
      hours: 1,
      minutes: 56,
    ));
    expect(remainingParts(const Duration(minutes: 12, seconds: 59)), (
      hours: 0,
      minutes: 12,
    ));
    expect(remainingParts(const Duration(seconds: 59)), (hours: 0, minutes: 0));
    expect(remainingParts(const Duration(hours: 2)), (hours: 2, minutes: 0));
    expect(remainingParts(const Duration(seconds: -5)), (hours: 0, minutes: 0));
  });

  group('newEpisodeCount (the folder card)', () {
    test('counts every untouched episode inside the window', () {
      final p = _pod([
        _ep('a', _now.subtract(const Duration(days: 1))),
        _ep('b', _now.subtract(const Duration(days: 3))),
        _ep('old', _now.subtract(const Duration(days: 8))),
        _ep('undated', null),
      ]);
      expect(newEpisodeCount(p, const {}, _now), 2);
    });

    test('played, started and archived episodes do not count', () {
      final p = _pod([
        _ep('played', _now.subtract(const Duration(hours: 1))),
        _ep('started', _now.subtract(const Duration(hours: 2))),
        _ep('archived', _now.subtract(const Duration(hours: 3))),
        _ep('fresh', _now.subtract(const Duration(hours: 4))),
      ]);
      expect(
        newEpisodeCount(p, {
          'played': const EpisodeState(played: true),
          'started': const EpisodeState(position: Duration(seconds: 5)),
          'archived': const EpisodeState(archived: true),
        }, _now),
        1,
      );
    });

    test('exactly 7 days old counts, one second more does not', () {
      final p = _pod([
        _ep('edge', _now.subtract(const Duration(days: 7))),
        _ep('past', _now.subtract(const Duration(days: 7, seconds: 1))),
      ]);
      expect(newEpisodeCount(p, const {}, _now), 1);
    });
  });
}
