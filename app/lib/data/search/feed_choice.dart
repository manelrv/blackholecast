import 'dart:async';

import '../../domain/podcast.dart';
import '../../domain/search_repository.dart';
import '../feed/feed_fetcher.dart';

/// The feed chosen for a search result and what it holds.
class ChosenFeed {
  const ChosenFeed(this.feedUrl, this.updated);

  final Uri feedUrl;
  final FeedUpdated updated;
  Podcast get podcast => updated.podcast;
}

/// Fetches every candidate feed of [result] at once with [fetcher] (its
/// timeout and size limits apply) and returns the one whose newest episode is
/// the latest (product spec S1, S3). A tie, or feeds without dates, goes to
/// the first candidate (Podcast Index's). A candidate that fails is skipped.
///
/// With [resolve] (`FeedPageFinder.resolveIvoox`), each candidate is first
/// mapped to the feed to fetch, so an iVoox mirror whose page names the
/// show's real feed competes as that feed (S6); candidates that map to the
/// same URL are fetched once.
///
/// Throws the [FeedFetchException] of the first candidate when none works.
Future<ChosenFeed> chooseFeed(
  FeedFetcher fetcher,
  SearchResult result, {
  Future<Uri> Function(Uri)? resolve,
}) async {
  final candidates = result.candidateFeedUrls;
  final mapped = resolve == null
      ? candidates
      : await Future.wait(candidates.map(resolve));
  final urls = mapped.toSet().toList();
  final fetched = await Future.wait([
    for (final url in urls) _fetch(fetcher, url),
  ]);
  ChosenFeed? best;
  DateTime? bestNewest;
  Object? firstError;
  for (var i = 0; i < urls.length; i++) {
    final outcome = fetched[i];
    if (outcome is! FeedUpdated) {
      firstError ??= outcome;
      continue;
    }
    final newest = _newest(outcome.podcast);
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

/// The fetched feed, or the [FeedFetchException] that stopped it.
Future<Object> _fetch(FeedFetcher fetcher, Uri url) async {
  try {
    final result = await fetcher.fetch(url);
    return result is FeedUpdated
        ? result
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
