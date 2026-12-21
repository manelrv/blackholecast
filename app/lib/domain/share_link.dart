/// Incoming share links (S8 of `odd/tasks/share-links.md`, D55): the link a
/// person sent (`https://share.blackholecast.com/<code>`, an episode at a
/// minute adds `?t=<seconds>`), what the server says it points to, and where
/// each kind opens.
///
/// Pure Dart: no Flutter, I/O or storage concerns.
library;

import 'search_repository.dart' show SearchErrorKind, SearchException;

/// The host of share links; the server's `BLACKHOLECAST_SHARE_HOST`.
const shareHost = 'share.blackholecast.com';

/// The custom scheme the share page's "Open in BlackholeCast" button can fall
/// back to (`blackholecast://share/<code>`), the same link as the https one.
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
  final segments = uri.pathSegments;
  // A trailing slash leaves one empty segment.
  final parts = segments.isNotEmpty && segments.last.isEmpty
      ? segments.sublist(0, segments.length - 1)
      : segments;
  if (parts.length != 1 || !_codePattern.hasMatch(parts.single)) return null;
  final t = uri.queryParameters['t'];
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
  /// The record behind [code]; null when the server does not know it, or when
  /// it is of a kind or shape this version cannot open. Throws a
  /// [SearchException] when the server cannot be asked or answers badly.
  Future<SharedItem?> byCode(String code);
}

/// [ShareApi] for a build without a server.
class UnconfiguredShareApi implements ShareApi {
  const UnconfiguredShareApi();

  @override
  Future<SharedItem?> byCode(String code) async => throw const SearchException(
    SearchErrorKind.notConfigured,
    'no server is configured',
  );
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
