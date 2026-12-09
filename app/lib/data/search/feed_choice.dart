import 'dart:async';

import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../feed/feed_fetcher.dart';

/// The feed chosen for a search result and what it holds.
class ChosenFeed {
  const ChosenFeed(this.feedUrl, this.podcast);

  final Uri feedUrl;
  final Podcast podcast;
}

/// Fetches every candidate feed of [result] at once with [fetcher] (its
/// timeout and size limits apply) and returns the one whose newest episode is
/// the latest (product spec S1, S3). A tie, or feeds without dates, goes to
/// the first candidate (Podcast Index's). A candidate that fails is skipped.
///
/// Throws the [FeedFetchException] of the first candidate when none works.
Future<ChosenFeed> chooseFeed(FeedFetcher fetcher, SearchResult result) async {
  final urls = result.candidateFeedUrls;
  final fetched = await Future.wait([
    for (final url in urls) _fetch(fetcher, url),
  ]);
  ChosenFeed? best;
  DateTime? bestNewest;
  Object? firstError;
  for (var i = 0; i < urls.length; i++) {
    final outcome = fetched[i];
    if (outcome is! Podcast) {
      firstError ??= outcome;
      continue;
    }
    final newest = _newest(outcome);
    final better =
        best == null ||
        (newest != null && (bestNewest == null || newest.isAfter(bestNewest)));
    if (better) {
      best = ChosenFeed(urls[i], outcome);
      bestNewest = newest;
    }
  }
  if (best != null) return best;
  throw firstError as FeedFetchException;
}

/// The podcast, or the [FeedFetchException] that stopped it.
Future<Object> _fetch(FeedFetcher fetcher, Uri url) async {
  try {
    final result = await fetcher.fetch(url);
    return result is FeedUpdated
        ? result.podcast
        : const FeedFetchException(FeedFetchErrorKind.network, 'not modified');
  } on FeedFetchException catch (e) {
    return e;
  }
}

DateTime? _newest(Podcast podcast) {
  DateTime? newest;
  for (final e in podcast.episodes) {
    final at = e.publishedAt;
    if (at != null && (newest == null || at.isAfter(newest))) newest = at;
  }
  return newest;
}
