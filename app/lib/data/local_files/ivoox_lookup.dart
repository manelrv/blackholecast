import '../../domain/local_files.dart';
import '../feed/feed_fetcher.dart';
import '../feed/feed_page_finder.dart';
import 'ivoox_match.dart';

/// Why a lookup on iVoox (S16) gave nothing.
enum IvooxLookupFailure {
  /// The page does not exist or names no podcast, or the feed does not hold
  /// the episode.
  notFound,

  /// iVoox could not be reached, or answered with an error.
  network,

  /// What iVoox sent is not a feed this app can read.
  parse,
}

class IvooxLookupException implements Exception {
  const IvooxLookupException(this.failure);

  final IvooxLookupFailure failure;

  @override
  String toString() => 'IvooxLookupException(${failure.name})';
}

/// What a lookup found.
class IvooxLookupFound {
  const IvooxLookupFound({
    required this.match,
    required this.feed,
    required this.followFeed,
    required this.followFeedConfirmed,
  });

  /// The episode's title, its podcast's title and a cover.
  final IvooxMatch match;

  /// The iVoox mirror feed that held the episode.
  final Uri feed;

  /// The feed to follow the podcast by (the show's own feed when its iVoox
  /// page names one, else [feed]).
  final Uri followFeed;

  /// Whether the show is identified: its iVoox page was read and named its
  /// feed (outside iVoox, or the mirror itself). False means [followFeed] is
  /// only the mirror and the show may be followed under another feed.
  final bool followFeedConfirmed;
}

/// S16 of `odd/tasks/i42-local-audio.md`: the data of an iVoox episode, from
/// its id, on the user's request.
///
/// The episode page `https://www.ivoox.com/x_rf_<id>_1.html` (redirects
/// followed) names the podcast it belongs to; the mirror feed of that podcast
/// holds the episode, found like S15 does (guid or `_mf_<id>_` enclosure).
/// Only the id is sent, to `www.ivoox.com` and `feeds.ivoox.com`, with the
/// app's user agent: no file name, no cookie, no user data. The audio is never
/// asked and nothing is stored here. No retries: one failure is one answer.
class IvooxLookup {
  IvooxLookup({required this._pages, required this._feeds});

  final FeedPageFinder _pages;
  final FeedFetcher _feeds;

  static final _id = RegExp(r'^\d{5,12}$');

  /// The only hosts a page request or redirect of the lookup may reach, over
  /// https. [FeedFetcher] for the mirror feed must be built with
  /// [feedHosts].
  static const _pageHosts = {'www.ivoox.com', 'ivoox.com'};
  static const feedHosts = {'feeds.ivoox.com'};

  /// Looks up the iVoox audio [id] (as `ivooxAudioId` reads it from a file
  /// name). Throws [IvooxLookupException].
  Future<IvooxLookupFound> lookup(String id) async {
    // Only digits can go into the URL.
    if (!_id.hasMatch(id)) {
      throw const IvooxLookupException(IvooxLookupFailure.notFound);
    }
    try {
      final feed = await _pages.ivooxEpisodeFeed(
        Uri.https('www.ivoox.com', '/x_rf_${id}_1.html'),
        hosts: _pageHosts,
      );
      if (feed == null) {
        throw const IvooxLookupException(IvooxLookupFailure.notFound);
      }
      final result = await _feeds.fetch(feed);
      if (result is! FeedUpdated) {
        throw const IvooxLookupException(IvooxLookupFailure.parse);
      }
      final podcast = result.podcast;
      final episode = podcast.episodes
          .where((e) => isIvooxEpisode(e.guid, e.enclosure.url.toString(), id))
          .firstOrNull;
      if (episode == null) {
        throw const IvooxLookupException(IvooxLookupFailure.notFound);
      }
      // Never throws; asks the podcast's page (its id only).
      final own = await _pages.resolveIvooxChecked(feed, hosts: _pageHosts);
      return IvooxLookupFound(
        match: IvooxMatch(
          title: episode.title,
          podcast: podcast.title,
          cover:
              remoteCoverUri(episode.imageUrl?.toString()) ??
              remoteCoverUri(podcast.imageUrl?.toString()),
        ),
        feed: feed,
        followFeed: own.feed,
        followFeedConfirmed: own.confirmed,
      );
    } on FeedFetchException catch (e) {
      throw IvooxLookupException(switch (e.kind) {
        FeedFetchErrorKind.notFound => IvooxLookupFailure.notFound,
        FeedFetchErrorKind.notAFeed ||
        FeedFetchErrorKind.tooLarge => IvooxLookupFailure.parse,
        _ => IvooxLookupFailure.network,
      });
    }
  }
}
