import 'podcast.dart';

/// Why the last refresh of a podcast failed, as the UI tells it.
enum RefreshProblem {
  /// The server refused the stored (or missing) credentials: the user must
  /// sign in again.
  unauthorized,

  /// Any other failure; trying again later may work.
  failed,
}

/// An episode a refresh found that the device did not have before.
class NewEpisode {
  const NewEpisode({
    required this.feedUrl,
    required this.podcastTitle,
    required this.episode,
  });

  /// Normalized feed URL of the podcast.
  final Uri feedUrl;
  final String podcastTitle;
  final Episode episode;
}

/// Outcome of refreshing every subscription.
class RefreshSummary {
  const RefreshSummary({required this.newEpisodes, required this.failed});

  final List<NewEpisode> newEpisodes;

  /// Number of feeds whose refresh failed.
  final int failed;
}
