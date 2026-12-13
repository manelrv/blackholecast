import 'podcast.dart';

/// Cache validators of a previous download, used for conditional requests.
class FeedValidators {
  const FeedValidators({this.etag, this.lastModified});

  /// Value of the `ETag` header, sent back as `If-None-Match`.
  final String? etag;

  /// Value of the `Last-Modified` header, sent back as `If-Modified-Since`.
  final String? lastModified;
}

/// Outcome of [FeedFetcher.fetch].
sealed class FeedFetchResult {
  const FeedFetchResult();
}

/// The feed was downloaded and parsed.
class FeedUpdated extends FeedFetchResult {
  const FeedUpdated({
    required this.podcast,
    required this.validators,
    this.movedTo,
    this.bodyHash,
    this.searchNotes,
  });

  /// Parsed feed. [Podcast.feedUrl] is the URL requested, without userinfo.
  final Podcast podcast;

  /// Validators from the response, to store for the next fetch.
  final FeedValidators validators;

  /// Final URL when every redirect on the way was permanent (301/308);
  /// null otherwise.
  final Uri? movedTo;

  /// SHA-256 (lower-case hex) of the raw response body: many hosts ignore
  /// conditional requests, so an unchanged hash tells the feed did not change.
  /// Null only for fetchers that do not read a body.
  final String? bodyHash;

  /// [plainTextFromHtml] of each distinct non-empty episode description, keyed
  /// by the description as parsed: the show notes the search index stores,
  /// prepared where the parsing ran (off the UI isolate for a large feed, S11).
  /// Null when the fetcher did not prepare them; the store then converts in
  /// place, with the same result.
  final Map<String, String>? searchNotes;
}

/// The server answered 304: the stored copy is still current.
class FeedNotModified extends FeedFetchResult {
  const FeedNotModified();
}
