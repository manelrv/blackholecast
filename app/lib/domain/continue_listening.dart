/// The "Continue listening" row of the library (S24).
library;

import 'episode_state_repository.dart';
import 'podcast.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// At most this many episodes are offered.
const continueListeningLimit = 10;

/// A started episode with its podcast and where the listener left it.
class ContinueItem {
  const ContinueItem(
    this.podcast,
    this.episode,
    this.position, {
    this.updatedAt,
  });

  final Podcast podcast;
  final Episode episode;
  final Duration position;

  /// When the listening state last changed; null when unknown.
  final DateTime? updatedAt;
}

/// The episodes to continue: [started] (already ordered, most recently
/// played first, and free of played and archived ones) kept in that order,
/// limited to those of [subscriptions] that still list them, at most
/// [continueListeningLimit].
List<ContinueItem> continueListening(
  List<StartedEpisode> started,
  List<Podcast> subscriptions,
) {
  final byFeed = {
    for (final p in subscriptions) normalizeFeedUrl(p.feedUrl): p,
  };
  final items = <ContinueItem>[];
  for (final s in started) {
    final podcast = byFeed[normalizeFeedUrl(s.ref.feedUrl)];
    if (podcast == null) continue;
    for (final episode in podcast.episodes) {
      if (episode.guid == s.ref.guid) {
        items.add(
          ContinueItem(podcast, episode, s.position, updatedAt: s.updatedAt),
        );
        break;
      }
    }
    if (items.length == continueListeningLimit) break;
  }
  return items;
}
