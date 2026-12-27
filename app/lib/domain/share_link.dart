/// Own share links (share-links S4, S7, S8, D55 of `odd/tasks/share-links.md`):
/// what the app tells the server about an item it shares, the link that comes
/// back (`https://share.blackholecast.com/CODE`, an episode at a minute adds
/// `?t=SECONDS`), the link a person sent, what the server says it points to,
/// and where each kind opens.
///
/// Pure Dart. The app never shares My files items nor a feed that is private
/// (URL userinfo, a secret-looking query parameter; stored credentials are
/// checked by the caller): [isShareableFeed].
library;

import 'feed_submission.dart' show isPublicUrl, isSubmittableFeedUrl;
import 'local_files.dart' show isLocalFeedUrl;
import 'plain_text.dart';
import 'podcast.dart';
import 'radio_station.dart';
import 'search_repository.dart' show SearchException;

enum ShareKind { episode, podcast, radio }

/// The longest description and titles the server accepts (characters).
const _maxDescription = 300;
const _maxTitle = 200;

/// The longest episode length the server accepts: two days.
const _maxDurationSeconds = 2 * 86400;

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
    this.durationSeconds,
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
        durationSeconds: _durationSeconds(episode.duration),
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

  /// Episodes: the length in whole seconds, when the feed gives one the server
  /// accepts; the share page draws the minute of a link on it.
  final int? durationSeconds;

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
    'durationSeconds': ?durationSeconds,
  };

  /// A length the server would refuse (none, under a second, over two days)
  /// is left out rather than failing the whole share.
  static int? _durationSeconds(Duration? d) {
    final seconds = d?.inSeconds;
    return seconds == null || seconds < 1 || seconds > _maxDurationSeconds
        ? null
        : seconds;
  }

  /// A cover the server would refuse (secret-looking, userinfo...) is left out
  /// rather than failing the whole share.
  static String? _cover(Uri? url) =>
      url != null && isPublicUrl(url.toString()) ? url.toString() : null;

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

/// The host of share links; the server's `BLACKHOLECAST_SHARE_HOST`.
const shareHost = 'share.blackholecast.com';

/// The custom scheme of the share page's "Open in BlackholeCast" button
/// (`blackholecast://share/<code>`), the same link as the https one.
const shareScheme = 'blackholecast';

final _codePattern = RegExp(r'^[a-z0-9]{8,10}$');
final _secondsPattern = RegExp(r'^[0-9]{1,6}$');

/// A share link: the record [code] and, for an episode, where to start.
class ShareLink {
  const ShareLink(this.code, {this.startAt});

  final String code;

  /// The `t` of the link; null when absent or not a positive number of
  /// seconds (a bad `t` does not stop the link from opening).
  final Duration? startAt;

  @override
  bool operator ==(Object other) =>
      other is ShareLink && other.code == code && other.startAt == startAt;

  @override
  int get hashCode => Object.hash(code, startAt);

  @override
  String toString() => 'ShareLink($code, $startAt)';
}

/// The share link in [text], or null when it is not one of ours: https on
/// [shareHost] (no user info or port), or `blackholecast://share/<code>`,
/// with exactly one path segment that is a code (8 to 10 lower-case letters
/// and digits, as the server issues).
ShareLink? parseShareLink(String? text) {
  if (text == null) return null;
  final uri = Uri.tryParse(text.trim());
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final ours = switch (scheme) {
    'https' => host == shareHost && uri.userInfo.isEmpty && !uri.hasPort,
    shareScheme => host == 'share' && uri.userInfo.isEmpty && !uri.hasPort,
    _ => false,
  };
  if (!ours) return null;
  // A malformed percent escape makes Uri throw when it decodes: not ours.
  final List<String> segments;
  try {
    segments = uri.pathSegments;
  } on Object {
    return null;
  }
  // A trailing slash leaves one empty segment.
  final parts = segments.isNotEmpty && segments.last.isEmpty
      ? segments.sublist(0, segments.length - 1)
      : segments;
  if (parts.length != 1 || !_codePattern.hasMatch(parts.single)) return null;
  String? t;
  try {
    t = uri.queryParameters['t'];
  } on Object {
    // A bad query does not stop the link from opening (no start time).
    t = null;
  }
  final seconds = t != null && _secondsPattern.hasMatch(t) ? int.parse(t) : 0;
  return ShareLink(
    parts.single,
    startAt: seconds > 0 ? Duration(seconds: seconds) : null,
  );
}

enum SharedKind { episode, podcast, radio }

/// The record a share link points to: the identity of the item and its
/// display metadata (all public).
class SharedItem {
  const SharedItem({
    required this.kind,
    required this.code,
    required this.title,
    this.feedUrl,
    this.episodeGuid,
    this.podcastGuid,
    this.stationId,
    this.podcastTitle,
    this.imageUrl,
    this.description,
  });

  final SharedKind kind;
  final String code;
  final String title;

  /// Episode and podcast: the feed, http or https.
  final Uri? feedUrl;
  final String? episodeGuid;
  final String? podcastGuid;

  /// Radio: a `stationuuid` or `curated:<slug>`.
  final String? stationId;
  final String? podcastTitle;
  final Uri? imageUrl;
  final String? description;
}

abstract interface class ShareApi {
  /// Creates (or finds) the link for [request]; throws [ShareException].
  Future<Uri> create(ShareRequest request);

  /// The record behind [code], read from the share host; null when it does
  /// not know it, or when it is of a kind or shape this version cannot open.
  /// Throws a [SearchException] when the host cannot be asked or answers
  /// badly.
  Future<SharedItem?> byCode(String code);
}

/// Where share links come from outside the app (the platform channel).
abstract interface class IncomingShareSource {
  /// Calls [onLink] for every share link opened with the app: the ones that
  /// arrived before this call (a cold start), once each, and every later one.
  void listen(void Function(ShareLink link) onLink);
}

/// No native side (tests, Windows, Linux, macOS).
class NoIncomingShareSource implements IncomingShareSource {
  const NoIncomingShareSource();

  @override
  void listen(void Function(ShareLink link) onLink) {}
}

enum ShareFailure {
  /// Unknown code, or a record this version cannot open.
  notFound,

  /// The server could not be reached or answered badly.
  failed,
}

/// What to open for a share link.
sealed class ShareResolution {
  const ShareResolution();
}

class ShareOpenEpisode extends ShareResolution {
  const ShareOpenEpisode(this.item, {this.startAt});

  final SharedItem item;

  /// The minute of the link: offered, never played on its own.
  final Duration? startAt;
}

class ShareOpenPodcast extends ShareResolution {
  const ShareOpenPodcast(this.item);

  final SharedItem item;
}

class ShareOpenRadio extends ShareResolution {
  const ShareOpenRadio(this.item);

  final SharedItem item;
}

class ShareUnavailable extends ShareResolution {
  const ShareUnavailable(this.reason);

  final ShareFailure reason;
}

/// Asks [api] for the record of [link] and says what it opens.
Future<ShareResolution> resolveShareLink(ShareApi api, ShareLink link) async {
  final SharedItem? item;
  try {
    item = await api.byCode(link.code);
  } on SearchException {
    return const ShareUnavailable(ShareFailure.failed);
  }
  if (item == null) return const ShareUnavailable(ShareFailure.notFound);
  return switch (item.kind) {
    SharedKind.episode => ShareOpenEpisode(item, startAt: link.startAt),
    SharedKind.podcast => ShareOpenPodcast(item),
    SharedKind.radio => ShareOpenRadio(item),
  };
}
