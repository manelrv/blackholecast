import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/up_next.dart';
import 'package:flutter_test/flutter_test.dart';

Episode ep(String guid, {Duration? duration, DateTime? at}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://example.com/$guid.mp3')),
  publishedAt: at,
  duration: duration,
);

final podcast = Podcast(
  feedUrl: Uri.parse('https://example.com/a.xml'),
  title: 'A',
  episodes: [
    ep('new', at: DateTime.utc(2026, 3)),
    ep('mid', at: DateTime.utc(2026, 2)),
    ep('old', at: DateTime.utc(2026, 1)),
  ],
);

void main() {
  group('episodeTimeLeft', () {
    test('unknown or zero length is null', () {
      expect(episodeTimeLeft(ep('a'), const EpisodeState()), isNull);
      expect(
        episodeTimeLeft(ep('a', duration: Duration.zero), const EpisodeState()),
        isNull,
      );
    });

    test('whole length unless started; never negative', () {
      final e = ep('a', duration: const Duration(minutes: 10));
      expect(
        episodeTimeLeft(e, const EpisodeState()),
        const Duration(minutes: 10),
      );
      expect(
        episodeTimeLeft(e, const EpisodeState(position: Duration(minutes: 4))),
        const Duration(minutes: 6),
      );
      expect(
        episodeTimeLeft(e, const EpisodeState(position: Duration(minutes: 40))),
        Duration.zero,
      );
      expect(
        episodeTimeLeft(
          e,
          const EpisodeState(played: true, position: Duration(minutes: 4)),
        ),
        const Duration(minutes: 10),
      );
    });
  });

  group('queueTimeLeft', () {
    test('empty queue', () {
      expect(queueTimeLeft(const []), (total: Duration.zero, unknown: 0));
    });

    test('adds the time left of started episodes', () {
      final r = queueTimeLeft([
        (ep('a', duration: const Duration(hours: 1)), const EpisodeState()),
        (
          ep('b', duration: const Duration(minutes: 30)),
          const EpisodeState(position: Duration(minutes: 10)),
        ),
      ]);
      expect(r, (total: const Duration(minutes: 80), unknown: 0));
    });

    test('unknown lengths are counted apart and add nothing', () {
      final r = queueTimeLeft([
        (ep('a', duration: const Duration(minutes: 5)), const EpisodeState()),
        (ep('b'), const EpisodeState()),
        (ep('c', duration: Duration.zero), const EpisodeState()),
      ]);
      expect(r, (total: const Duration(minutes: 5), unknown: 2));
    });
  });

  group('nextEpisodeOfPodcast', () {
    test('the next newer unplayed, unarchived episode', () {
      final old = podcast.episodes[2];
      expect(
        nextEpisodeOfPodcast(podcast.episodes, old, const {})?.guid,
        'mid',
      );
      expect(
        nextEpisodeOfPodcast(podcast.episodes, old, {
          'mid': const EpisodeState(played: true),
        })?.guid,
        'new',
      );
      expect(
        nextEpisodeOfPodcast(podcast.episodes, old, {
          'mid': const EpisodeState(archived: true),
        })?.guid,
        'new',
      );
      expect(
        nextEpisodeOfPodcast(podcast.episodes, old, {
          'mid': const EpisodeState(position: Duration(minutes: 1)),
        })?.guid,
        'mid',
      );
    });

    test('null after the newest, or for an unlisted episode', () {
      expect(
        nextEpisodeOfPodcast(podcast.episodes, podcast.episodes[0], const {}),
        isNull,
      );
      expect(
        nextEpisodeOfPodcast(podcast.episodes, ep('zzz'), const {}),
        isNull,
      );
      expect(
        nextEpisodeOfPodcast(podcast.episodes, podcast.episodes[2], {
          'mid': const EpisodeState(played: true),
          'new': const EpisodeState(archived: true),
        }),
        isNull,
      );
    });
  });

  group('thenAfterQueue', () {
    Episode? then({bool autoplay = true, bool cont = true, Podcast? stored}) =>
        thenAfterQueue(
          autoplayQueue: autoplay,
          continueWithPodcast: cont,
          stored: stored ?? podcast,
          last: podcast.episodes[2],
          states: const {},
        );

    test('the next episode when both settings are on', () {
      expect(then()?.guid, 'mid');
    });

    test('null when either setting is off or the podcast is not stored', () {
      expect(then(cont: false), isNull);
      expect(then(autoplay: false), isNull);
      expect(
        thenAfterQueue(
          autoplayQueue: true,
          continueWithPodcast: true,
          stored: null,
          last: podcast.episodes[2],
          states: const {},
        ),
        isNull,
      );
    });
  });
}
