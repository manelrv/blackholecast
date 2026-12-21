/// Own share links (share-links S4, S7, D55): what the app tells the server
/// about an item it shares, and what comes back.
///
/// Pure Dart. The app never shares My files items nor a feed that is private
/// (URL userinfo, a secret-looking query parameter; stored credentials are
/// checked by the caller): [isShareableFeed].
library;

import 'feed_submission.dart' show isSubmittableFeedUrl;
import 'local_files.dart' show isLocalFeedUrl;
import 'plain_text.dart';
import 'podcast.dart';
import 'radio_station.dart';

enum ShareKind { episode, podcast, radio }

/// The longest description and titles the server accepts (characters).
const _maxDescription = 300;
const _maxTitle = 200;

/// Whether [feedUrl] may be shared as far as its URL says: not a My files
/// item and [isSubmittableFeedUrl] (the server's own rule). Stored
/// credentials are a separate check, against the credential store.
bool isShareableFeed(Uri feedUrl) =>
    !isLocalFeedUrl(feedUrl) && isSubmittableFeedUrl(feedUrl.toString());

/// The body of `POST /v1/shares`, built from the item to share.
class ShareRequest {
  const ShareRequest({
    required this.kind,
    required this.title,
    this.feedUrl,
    this.episodeGuid,
    this.stationId,
    this.podcastTitle,
    this.imageUrl,
    this.description,
  });

  factory ShareRequest.episode(Podcast podcast, Episode episode) =>
      ShareRequest(
        kind: ShareKind.episode,
        feedUrl: podcast.feedUrl.toString(),
        episodeGuid: episode.guid,
        title: _cut(episode.title, _maxTitle),
        podcastTitle: _cut(podcast.title, _maxTitle),
        imageUrl: _cover(episode.imageUrl ?? podcast.imageUrl),
        description: _description(episode.description),
      );

  factory ShareRequest.podcast(Podcast podcast) => ShareRequest(
    kind: ShareKind.podcast,
    feedUrl: podcast.feedUrl.toString(),
    title: _cut(podcast.title, _maxTitle),
    imageUrl: _cover(podcast.imageUrl),
    description: _description(podcast.description),
  );

  factory ShareRequest.radio(RadioStation station) => ShareRequest(
    kind: ShareKind.radio,
    stationId: station.id,
    title: _cut(station.name, _maxTitle),
    imageUrl: _cover(
      station.favicon == null ? null : Uri.tryParse(station.favicon!),
    ),
  );

  final ShareKind kind;
  final String title;
  final String? feedUrl;
  final String? episodeGuid;
  final String? stationId;
  final String? podcastTitle;
  final String? imageUrl;
  final String? description;

  /// The JSON body: fields that do not apply are left out.
  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'feedUrl': ?feedUrl,
    'episodeGuid': ?episodeGuid,
    'stationId': ?stationId,
    'title': title,
    'podcastTitle': ?podcastTitle,
    'imageUrl': ?imageUrl,
    'description': ?description,
  };

  /// A cover the server would refuse (secret-looking, userinfo...) is left out
  /// rather than failing the whole share.
  static String? _cover(Uri? url) =>
      url != null && isSubmittableFeedUrl(url.toString())
      ? url.toString()
      : null;

  static String? _description(String? html) {
    if (html == null) return null;
    final text = plainTextFromHtml(html);
    return text.isEmpty ? null : _cut(text, _maxDescription);
  }

  /// [text] of at most [max] characters, ending in "…" when it was cut.
  static String _cut(String text, int max) {
    final runes = text.runes.toList();
    if (runes.length <= max) return text;
    return '${String.fromCharCodes(runes.take(max - 1)).trimRight()}…';
  }
}

/// [link] at the minute [at]: `?t=<whole seconds>`.
Uri shareLinkAt(Uri link, Duration at) => link.replace(
  queryParameters: {...link.queryParameters, 't': '${at.inSeconds}'},
);

/// The link could not be created: offline, a server error or an answer that
/// is not a link. Nothing is shared.
class ShareException implements Exception {
  const ShareException([this.message = 'the share link could not be created']);

  final String message;

  @override
  String toString() => 'ShareException: $message';
}

abstract interface class ShareApi {
  /// Creates (or finds) the link for [request]; throws [ShareException].
  Future<Uri> create(ShareRequest request);
}
