import 'package:blackholecast/app/app_info.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';

void main() {
  test(
    'repository fetches with the app User-Agent and feeds the stream',
    () async {
      final agents = <String?>[];
      final client = MockClient((request) async {
        agents.add(request.headers['User-Agent']);
        return http.Response(
          '<rss version="2.0"><channel><title>T</title></channel></rss>',
          200,
        );
      });
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(client),
          databaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(subscriptionsProvider, (_, _) {});
      await container
          .read(podcastRepositoryProvider)
          .subscribe(Uri.parse('https://a.example.com/f'));
      await pumpEventQueue();

      expect(agents, [userAgent]);
      expect(sub.read().value!.map((p) => p.title), ['T']);
    },
  );

  test('repository providers are backed by the database', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);

    expect(
      container.read(podcastRepositoryProvider),
      isA<DriftPodcastRepository>(),
    );
    expect(
      container.read(episodeStateRepositoryProvider),
      isA<DriftEpisodeStateRepository>(),
    );
  });

  test('episode tap hook plays the episode on the player', () async {
    final player = FakeEpisodePlayer();
    final container = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        episodeStateRepositoryProvider.overrideWithValue(
          FakeEpisodeStateRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);
    final podcast = Podcast(
      feedUrl: Uri.parse('https://a.example.com/f'),
      title: 'T',
    );
    final episode = Episode(
      guid: 'g',
      title: 'E',
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/e.mp3')),
    );
    container.read(episodeTapProvider)(podcast, episode);

    expect(player.playCalls.single.$1, same(podcast));
    expect(player.playCalls.single.$2, same(episode));
  });

  test('playback state provider starts idle and follows the player', () async {
    final player = FakeEpisodePlayer();
    final container = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        episodeStateRepositoryProvider.overrideWithValue(
          FakeEpisodeStateRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(playbackStateProvider, (_, _) {});
    await pumpEventQueue();
    expect(sub.read().value!.episode, isNull);

    player.emit(PlaybackState.idle.copyWith(playing: true));
    await pumpEventQueue();
    expect(sub.read().value!.playing, isTrue);
  });

  test('using playback saves the listening position, until disposed', () async {
    final player = FakeEpisodePlayer();
    final states = FakeEpisodeStateRepository();
    final container = ProviderContainer(
      overrides: [
        episodePlayerProvider.overrideWithValue(player),
        episodeStateRepositoryProvider.overrideWithValue(states),
      ],
    );
    final feed = Uri.parse('https://a.example.com/f');
    final podcast = Podcast(feedUrl: feed, title: 'T');
    final episode = Episode(
      guid: 'g',
      title: 'E',
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/e.mp3')),
    );
    container.listen(playbackStateProvider, (_, _) {});
    container.read(episodeTapProvider)(podcast, episode);
    await pumpEventQueue();
    await player.seek(const Duration(seconds: 30));
    await pumpEventQueue();
    expect(states.savePositionCalls, [
      (feed, 'g', const Duration(seconds: 30)),
    ]);

    container.dispose();
    await player.seek(const Duration(seconds: 60));
    await pumpEventQueue();
    expect(states.savePositionCalls, hasLength(1));
  });

  test('episode states provider follows the repository', () async {
    final states = FakeEpisodeStateRepository();
    final container = ProviderContainer(
      overrides: [episodeStateRepositoryProvider.overrideWithValue(states)],
    );
    addTearDown(container.dispose);
    final feed = Uri.parse('https://a.example.com/f');
    final sub = container.listen(episodeStatesProvider(feed), (_, _) {});
    await pumpEventQueue();
    expect(sub.read().value, isEmpty);
    await states.markPlayed(feed, 'g');
    await pumpEventQueue();
    expect(sub.read().value!['g']!.played, isTrue);
  });
}
