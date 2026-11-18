import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/app_info.dart';
import '../data/feed/feed_fetcher.dart';
import '../data/library/in_memory_podcast_repository.dart';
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

/// Called when the user taps an episode of [podcast]. A no-op until the
/// player exists; override or redefine it to start playback.
final episodeTapProvider = Provider<void Function(Podcast, Episode)>(
  (ref) => (podcast, episode) {},
);
