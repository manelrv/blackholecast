import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

const _kexp = RadioStation(
  id: 'kexp',
  name: 'KEXP',
  streamUrl: 'https://radio.test/kexp',
);
final _noon = DateTime.utc(2026, 12, 16, 12);

void main() {
  test('no station was played: nothing to offer', () {
    expect(resumeStation(null, hasEpisode: false), isNull);
    expect(
      resumeStation(null, hasEpisode: true, episodeChangedAt: _noon),
      isNull,
    );
  });

  test('a station and no episode to continue: the station', () {
    expect(resumeStation(LastStation(_kexp, _noon), hasEpisode: false), _kexp);
  });

  test('the station played after the episode: the station', () {
    final last = LastStation(_kexp, _noon);
    expect(
      resumeStation(
        last,
        hasEpisode: true,
        episodeChangedAt: _noon.subtract(const Duration(minutes: 1)),
      ),
      _kexp,
    );
  });

  test('the episode changed after the station: the episode (D49)', () {
    final last = LastStation(_kexp, _noon);
    expect(
      resumeStation(
        last,
        hasEpisode: true,
        episodeChangedAt: _noon.add(const Duration(minutes: 1)),
      ),
      isNull,
    );
    expect(
      resumeStation(last, hasEpisode: true, episodeChangedAt: _noon),
      isNull,
      reason: 'a tie keeps the episode',
    );
  });

  test('an episode with no known time stays (D49 unchanged)', () {
    expect(resumeStation(LastStation(_kexp, _noon), hasEpisode: true), isNull);
  });
}
