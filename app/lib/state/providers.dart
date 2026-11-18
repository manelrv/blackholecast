import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/app_info.dart';
import '../data/feed/feed_fetcher.dart';
import '../data/library/in_memory_podcast_repository.dart';
import '../data/player/just_audio_episode_player.dart';
import '../domain/episode_player.dart';
import '../domain/podcast.dart';
import '../domain/podcast_repository.dart';

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final feedFetcherProvider = Provider<FeedFetcher>(
  (ref) =>
      FeedFetcher(client: ref.watch(httpClientProvider), userAgent: userAgent),
);

/// In-memory until the local database arrives.
final podcastRepositoryProvider = Provider<PodcastRepository>(
  (ref) => InMemoryPodcastRepository(ref.watch(feedFetcherProvider)),
);

final subscriptionsProvider = StreamProvider<List<Podcast>>(
  (ref) => ref.watch(podcastRepositoryProvider).watchSubscriptions(),
);

/// Foreground audio player, disposed with the container.
final episodePlayerProvider = Provider<EpisodePlayer>((ref) {
  final player = JustAudioEpisodePlayer();
  ref.onDispose(player.dispose);
  return player;
});

/// The current playback state, [PlaybackState.idle] before anything plays.
final playbackStateProvider = StreamProvider<PlaybackState>((ref) async* {
  final player = ref.watch(episodePlayerProvider);
  yield player.state;
  yield* player.states;
});

/// Called when the user taps an episode of [podcast]: starts playing it.
final episodeTapProvider = Provider<void Function(Podcast, Episode)>((ref) {
  final player = ref.watch(episodePlayerProvider);
  return (podcast, episode) => player.play(podcast, episode);
});
