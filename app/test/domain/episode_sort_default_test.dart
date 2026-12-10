import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

/// Which order a podcast shows (D45, S2, S3): its own, else the global default
/// for an episodic podcast, else the listening order of a serial one.
void main() {
  test('an episodic podcast without its own order follows the global '
      'default', () {
    for (final global in EpisodeSort.values) {
      expect(
        episodeSortFor(PodcastType.episodic, globalDefault: global),
        global,
      );
    }
  });

  test('a serial podcast without its own order keeps the listening order '
      '(oldest first) whatever the global default is', () {
    for (final global in EpisodeSort.values) {
      expect(episodeSortFor(PodcastType.serial, globalDefault: global), isNull);
    }
    expect(defaultEpisodeSort(PodcastType.serial), EpisodeSort.oldest);
    expect(
      defaultEpisodeSort(PodcastType.serial, global: EpisodeSort.longest),
      EpisodeSort.oldest,
    );
  });

  test('its own order wins over the global default, for both types', () {
    for (final type in PodcastType.values) {
      expect(
        episodeSortFor(
          type,
          own: EpisodeSort.shortest,
          globalDefault: EpisodeSort.oldest,
        ),
        EpisodeSort.shortest,
      );
    }
  });

  test('the order a podcast follows when it has none', () {
    expect(
      defaultEpisodeSort(PodcastType.episodic, global: EpisodeSort.longest),
      EpisodeSort.longest,
    );
    expect(defaultEpisodeSort(PodcastType.episodic), EpisodeSort.newest);
  });
}
