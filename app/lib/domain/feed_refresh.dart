import 'podcast.dart';

/// Why the last refresh of a podcast failed, as the UI tells it.
enum RefreshProblem {
  /// The server refused the stored (or missing) credentials: the user must
  /// sign in again.
  unauthorized,

  /// The feed has a saved login that the keychain cannot read, so no request
  /// was sent. Signing in again overwrites the unreadable entry.
  loginUnreadable,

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

/// How far a refresh of every subscription has got: [done] of [total] feeds
/// finished, a failed or skipped feed counting as done.
class RefreshProgress {
  const RefreshProgress(this.done, this.total);

  final int done;
  final int total;

  @override
  bool operator ==(Object other) =>
      other is RefreshProgress && other.done == done && other.total == total;

  @override
  int get hashCode => Object.hash(done, total);

  @override
  String toString() => 'RefreshProgress($done of $total)';
}

/// Outcome of refreshing every subscription.
class RefreshSummary {
  const RefreshSummary({
    required this.newEpisodes,
    required this.failed,
    this.attempted = 0,
    this.reachedNetwork = false,
  });

  final List<NewEpisode> newEpisodes;

  /// Number of feeds whose refresh failed.
  final int failed;

  /// Number of feeds that were actually refreshed (fetched or failed trying):
  /// feeds skipped (unreadable keychain, sign-in running, not subscribed any
  /// more) are not counted. 0 when unknown.
  final int attempted;

  /// At least one request got an answer from a server: a feed refreshed, or
  /// failed for a reason other than `network` / `timeout` (an error status,
  /// a refused login, an unreadable body). False for a fully offline run and
  /// when unknown.
  final bool reachedNetwork;

  /// Every feed that was attempted failed (typically: offline).
  bool get allFailed => failed > 0 && failed == attempted;
}
