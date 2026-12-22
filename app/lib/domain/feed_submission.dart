/// Submitting a podcast the user added by link to the open podcast index (S5).
///
/// Pure Dart. The app never submits a private feed: stored credentials, URL
/// userinfo, a secret-looking query parameter, a private path word or a
/// paid-feed host all refuse, without a request.
library;

import 'dart:convert';

import 'podcast_repository.dart' show normalizeFeedUrl;

/// What the server answered to a submission.
enum SubmitResult { known, submitted }

/// Query parameter names (lower case) that suggest a credential or a signed
/// URL. Mirrors `secretQueryNames` in `server/internal/httpapi/submit.go`:
/// keep both lists identical.
const secretQueryNames = <String>{
  'token', 'key', 'auth', 'secret', 'sig', 'signature', 'password', 'pass',
  'user', 'uid', 'id_token',
  // Presigned / signed URL formats.
  'x-amz-signature', 'x-amz-credential', 'x-amz-security-token',
  'awsaccesskeyid', 'key-pair-id', 'policy',
  'googleaccessid', 'x-goog-signature', 'x-goog-credential',
};

/// Whole words that, in a feed URL's path, mark a feed made for one listener
/// or one paying audience. Mirrors `privatePathWords` in
/// `server/internal/httpapi/submit.go`: keep both lists identical.
const privatePathWords = <String>{
  'private',
  'token',
  'secret',
  'auth',
  'premium',
  'member',
  'members',
  'subscriber',
  'subscribers',
  'patron',
  'patrons',
};

/// Hosts of members-only feeds (and their subdomains). Mirrors
/// `paidFeedHosts` in `server/internal/httpapi/submit.go`.
const paidFeedHosts = <String>[
  'supercast.com',
  'patreon.com',
  'memberful.com',
  'supportingcast.fm',
];

final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

const _maxFeedUrlBytes = 2048;

/// Whether [feedUrl] may be submitted or shared: the server's `validSubmitURL`
/// without its `privateFeedURL`. http or https, a host, no userinfo, no
/// whitespace or control characters, at most 2048 bytes, no query parameter
/// named in [secretQueryNames] (compared case-insensitively after
/// percent-decoding), no path word from [privatePathWords] (the decoded path
/// split on anything but letters and digits, case-insensitively) and no host
/// from [paidFeedHosts]. Long random ids alone do not count.
bool isSubmittableFeedUrl(String feedUrl) {
  if (feedUrl.isEmpty || utf8.encode(feedUrl).length > _maxFeedUrlBytes) {
    return false;
  }
  for (final r in feedUrl.runes) {
    if (r <= 0x20 || (r >= 0x7f && r <= 0x9f)) return false;
  }
  final uri = Uri.tryParse(feedUrl);
  if (uri == null || uri.host.isEmpty || _hasUserInfo(feedUrl)) {
    return false;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  for (final pair in uri.query.split(RegExp('[&;]'))) {
    var name = pair.split('=').first;
    try {
      name = Uri.decodeQueryComponent(name);
    } on Object {
      // keep the raw name, like the server
    }
    if (secretQueryNames.contains(name.toLowerCase())) return false;
  }
  var host = uri.host.toLowerCase();
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (paidFeedHosts.any((d) => host == d || host.endsWith('.$d'))) {
    return false;
  }
  final path = uri.pathSegments.join('/').toLowerCase();
  if (path.split(_notWord).any(privatePathWords.contains)) return false;
  return true;
}

/// Whether the authority of [url] has a userinfo part, even an empty one
/// (`https://@host/`), which [Uri] does not report.
bool _hasUserInfo(String url) {
  final start = url.indexOf('//');
  if (start < 0) return false;
  final rest = url.substring(start + 2);
  final end = rest.indexOf(RegExp('[/?#]'));
  return (end < 0 ? rest : rest.substring(0, end)).contains('@');
}

typedef SubmitSend = Future<SubmitResult> Function(
  String accessToken,
  String feedUrl,
);

/// Asks our server to submit a feed the user added by link. Fire-and-forget by
/// design: [submit] never throws, and a failure is only logged (never with the
/// URL). At most one request per feed per app session.
class FeedSubmitter {
  FeedSubmitter({
    required this._accessToken,
    required this._hasStoredCredentials,
    required this._send,
    this._log,
  });

  final Future<String?> Function() _accessToken;
  final Future<bool> Function(Uri feedUrl) _hasStoredCredentials;
  final SubmitSend _send;
  final void Function(String message)? _log;
  final _attempted = <String>{};

  /// The server's answer, or null when nothing was submitted: refused as
  /// given, signed out, already attempted this session, or failed.
  /// [withCredentials]: the user entered a login for this feed.
  Future<SubmitResult?> submit(
    Uri feedUrl, {
    bool withCredentials = false,
  }) async {
    if (withCredentials || !isSubmittableFeedUrl(feedUrl.toString())) {
      return null;
    }
    final key = normalizeFeedUrl(feedUrl).toString();
    // Marked before any await: two calls in a row send one request.
    if (!_attempted.add(key)) return null;
    try {
      // A keychain that cannot say is treated as "has credentials".
      if (await _hasStoredCredentials(feedUrl)) return null;
      final token = await _accessToken();
      if (token == null) {
        _attempted.remove(key); // signed out: the feed is not used up
        return null;
      }
      return await _send(token, feedUrl.toString());
    } on Object catch (e) {
      _log?.call('podcast submission failed: ${e.runtimeType}');
      return null;
    }
  }
}
