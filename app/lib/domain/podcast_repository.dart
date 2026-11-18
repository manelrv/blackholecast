import 'feed_credentials.dart';
import 'podcast.dart';

/// The user's subscriptions.
abstract interface class PodcastRepository {
  /// Emits the current subscriptions on listen and after every change,
  /// ordered by title (case-insensitive).
  Stream<List<Podcast>> watchSubscriptions();

  /// Fetches [feedUrl] and stores the podcast; subscribing again to the same
  /// feed (see [normalizeFeedUrl]) replaces the stored podcast.
  ///
  /// Throws the fetcher's `FeedFetchException` on failure, leaving the
  /// subscriptions unchanged.
  Future<Podcast> subscribe(Uri feedUrl, {FeedCredentials? credentials});

  /// Removes the subscription for [feedUrl]; unknown feeds are ignored.
  Future<void> unsubscribe(Uri feedUrl);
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
