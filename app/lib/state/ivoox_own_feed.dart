import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/feed/feed_fetcher.dart';
import '../domain/feed_discovery.dart';
import 'providers.dart';

/// The show's own feed named by the page of an iVoox subscription, and the
/// date of its newest episode.
class IvooxOwnFeed {
  const IvooxOwnFeed(this.feedUrl, this.newest);

  final Uri feedUrl;
  final DateTime newest;
}

/// The own feed of the iVoox subscription [feedUrl] (a normalized URL), or
/// null: not an iVoox feed, the page names no feed outside iVoox, the feed
/// cannot be read or has no dated episode. Asked when the podcast screen of
/// an iVoox subscription opens, and kept for the session, so a podcast is
/// checked once and refreshes add no requests; a failure is kept too and
/// shows nothing (S2 of `odd/tasks/ivoox-current-feed.md`).
final ivooxOwnFeedProvider = FutureProvider.family<IvooxOwnFeed?, Uri>((
  ref,
  feedUrl,
) async {
  if (FeedDiscovery.ivooxPodcastId(feedUrl) == null) return null;
  final own = await ref.read(feedPageFinderProvider).resolveIvoox(feedUrl);
  if (FeedDiscovery.ivooxPodcastId(own) != null) return null;
  try {
    final result = await ref.read(feedFetcherProvider).fetch(own);
    if (result is! FeedUpdated) return null;
    DateTime? newest;
    for (final episode in result.podcast.episodes) {
      final at = episode.publishedAt;
      if (at != null && (newest == null || at.isAfter(newest))) newest = at;
    }
    return newest == null ? null : IvooxOwnFeed(own, newest);
  } on FeedFetchException {
    return null;
  }
});
