import 'feed_credentials.dart';
import 'feed_fetch_result.dart' show FeedUpdated;
import 'feed_refresh.dart';
import 'podcast.dart';

/// The user's subscriptions.
abstract interface class PodcastRepository {
  /// Emits the current subscriptions on listen and after every change,
  /// ordered by title (case-insensitive).
  Stream<List<Podcast>> watchSubscriptions();

  /// What Home needs of the subscriptions, cheaply (T2b of
  /// `odd/tasks/build-23.md`): the same podcasts in the same order as
  /// [watchSubscriptions], but each carries only the episodes Home can show:
  /// those published within the new-episode window (and a day more, a bound
  /// that only ever errs on the side of including) and those the listener
  /// started and did not finish, in feed order. Everything Home derives from
  /// them (the new episodes and their groups, the continue-listening items,
  /// the number of subscriptions) equals what the full list gives; nothing
  /// else may read `episodes` of a podcast from here, and no screen may use
  /// one in place of the stored podcast (`homePodcastsProvider` marks them
  /// [Podcast.partial]; implementations need not).
  Stream<List<Podcast>> watchHomePodcasts();

  /// Fetches [feedUrl] and stores the podcast; subscribing again to the same
  /// feed (see [normalizeFeedUrl]) replaces the stored podcast.
  ///
  /// [previewFeed] is an optional result of fetching [feedUrl] with
  /// [defaultEpisodeCap] for its preview. It is reused only for the same feed
  /// and cap, and not when subscribing with credentials.
  ///
  /// Throws the fetcher's `FeedFetchException` on failure, leaving the
  /// subscriptions unchanged.
  Future<Podcast> subscribe(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedUpdated? previewFeed,
  });

  /// Removes the subscription for [feedUrl]; unknown feeds are ignored.
  Future<void> unsubscribe(Uri feedUrl);

  /// Fetches [feedUrl] again (conditional GET) and updates the stored podcast
  /// in place; returns the episodes whose GUID was not stored before (empty
  /// when the feed did not change). [credentials], when given, win over the
  /// stored ones and are kept only after a successful fetch. A feed that is
  /// not subscribed is ignored and returns an empty list, except with
  /// [credentials] (a sign-in): that throws [PodcastNotSubscribedException],
  /// and succeeds only when a fresh response parsed and the login was saved.
  ///
  /// A failure is recorded for [watchRefreshProblem] and rethrown (the
  /// fetcher's `FeedFetchException`); the stored episodes stay as they were.
  Future<List<Episode>> refresh(Uri feedUrl, {FeedCredentials? credentials});

  /// For a podcast whose feed is too large to keep whole (see
  /// `Podcast.totalEpisodes`): raises the number of newest episodes kept by
  /// [episodeCapStep], reads the whole feed again (no conditional request,
  /// whatever the server says) and stores the new cap with the episodes, so
  /// later refreshes keep it. The episodes it brings in are not announced as
  /// new. Does nothing for a feed that is not subscribed. A failure is
  /// recorded and rethrown like [refresh], and leaves the cap and the
  /// episodes as they were.
  Future<void> loadMoreEpisodes(Uri feedUrl);

  /// Refreshes every active subscription, a few at a time. A failing feed is
  /// counted, never thrown: the others still refresh. [onProgress] is called
  /// with `(0, total)` when it starts and again each time a feed is done
  /// (success, failure or skipped).
  Future<RefreshSummary> refreshAll({
    void Function(RefreshProgress progress)? onProgress,
  });

  /// After a remote unsubscribe was applied (sync): deletes the podcast's
  /// downloads and its saved login, under the podcast's own lock, only if it
  /// is still the tombstone that was written as [revision] (not when it was
  /// subscribed again meanwhile).
  Future<void> cleanUpRemoteUnsubscribe(Uri feedUrl, int revision);

  /// The problem of the last refresh of [feedUrl]: emits on listen and after
  /// every change; null when the last refresh succeeded (or never failed).
  Stream<RefreshProblem?> watchRefreshProblem(Uri feedUrl);

  /// The subscribed feeds (normalized, [normalizeFeedUrl]) whose last refresh
  /// was skipped because their saved login cannot be read: emits on listen and
  /// after every change. One query for the whole Library, so its rows do not
  /// each watch the podcasts table.
  Stream<Set<Uri>> watchLoginUnreadableFeeds();
}

/// An explicit-login [PodcastRepository.refresh] found the podcast missing or
/// unsubscribed: nothing was fetched or saved.
class PodcastNotSubscribedException implements Exception {
  const PodcastNotSubscribedException();

  @override
  String toString() => 'PodcastNotSubscribedException()';
}

/// Key of a subscription: lower-case scheme and host, default port
/// (80 for http, 443 for https), fragment and userinfo removed.
Uri normalizeFeedUrl(Uri url) {
  final scheme = url.scheme.toLowerCase();
  final defaultPort = switch (scheme) {
    'http' => 80,
    'https' => 443,
    _ => null,
  };
  final hasExplicitPort = url.hasPort && url.port != defaultPort;
  return Uri(
    scheme: scheme,
    host: url.host.toLowerCase(),
    port: hasExplicitPort ? url.port : null,
    path: url.path,
    query: url.hasQuery ? url.query : null,
  );
}
