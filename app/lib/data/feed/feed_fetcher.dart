import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

import '../../domain/feed_credentials.dart';
import '../../domain/plain_text.dart';
import '../../domain/podcast.dart';
import 'feed_parser.dart';

export '../../domain/feed_credentials.dart';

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

enum FeedFetchErrorKind {
  invalidUrl,
  network,
  timeout,
  unauthorized,
  notFound,
  httpStatus,
  tooManyRedirects,
  tooLarge,
  notAFeed,
}

/// Thrown by [FeedFetcher.fetch]. The message never contains credentials or
/// the request URL.
class FeedFetchException implements Exception {
  const FeedFetchException(this.kind, this.message, {this.statusCode});

  final FeedFetchErrorKind kind;

  /// HTTP status, when the error comes from a response.
  final int? statusCode;
  final String message;

  /// Whether trying again can succeed: a network error, a timeout, a server
  /// error (5xx) or a rate limit (429, 408). A missing, forbidden, malformed
  /// or oversized-redirect feed fails the same way every time.
  bool get retryable => switch (kind) {
    FeedFetchErrorKind.network || FeedFetchErrorKind.timeout => true,
    FeedFetchErrorKind.httpStatus => switch (statusCode) {
      final status? => status >= 500 || status == 429 || status == 408,
      null => false,
    },
    _ => false,
  };

  @override
  String toString() =>
      'FeedFetchException(${kind.name}'
      '${statusCode == null ? '' : ', $statusCode'}): $message';
}

/// Downloads a feed over HTTP and parses it with [FeedParser].
///
/// - Every request carries [userAgent].
/// - Only `http` and `https` URLs are accepted.
/// - Basic auth comes from `credentials` or, failing that, from the URL
///   userinfo, and is sent as an `Authorization` header; userinfo is never
///   part of a request URL. Tokens in the query string are sent unchanged.
/// - Redirects are followed manually, up to [maxRedirects]. `Authorization`
///   is dropped once a redirect changes scheme, host or port.
/// - Conditional GET with `ETag` / `Last-Modified` validators.
/// - The body is limited to [maxBytes]; the whole fetch to [timeout].
class FeedFetcher {
  FeedFetcher({
    required this._client,
    required this._userAgent,
    this._parser = const FeedParser(),
    this._timeout = const Duration(seconds: 30),
    this._maxBytes = 20 * 1024 * 1024,
    this._maxRedirects = 5,
    this._isolateMinBytes = defaultIsolateMinBytes,
  });

  final http.Client _client;
  final String _userAgent;
  final FeedParser _parser;
  final Duration _timeout;
  final int _maxBytes;
  final int _maxRedirects;
  final int _isolateMinBytes;

  /// Bodies of at least this many bytes are decoded, hashed and parsed in a
  /// short-lived isolate, smaller ones in place. Measured on a desktop
  /// host: the isolate hop costs about 0.3 ms, while decode + hash + parse is
  /// about 1.2 ms at 17 KiB, 1.9 ms at 35 KiB, 12 ms at 350 KiB and 33 ms at
  /// 1 MiB, so from about 32 KiB the hop is cheaper than blocking the UI
  /// isolate (a frame is 16 ms); below it the parse is not worth a hop.
  static const defaultIsolateMinBytes = 32 * 1024;

  /// Fetches and parses [feedUrl].
  ///
  /// Throws [FeedFetchException] on every failure.
  Future<FeedFetchResult> fetch(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedValidators? validators,
  }) async {
    _requireHttp(feedUrl);
    if (feedUrl.userInfo.isNotEmpty &&
        credentialsFromUserInfo(feedUrl) == null) {
      // Malformed percent escape. Fixed text: the userinfo is a secret.
      throw const FeedFetchException(
        FeedFetchErrorKind.invalidUrl,
        'the feed URL has an invalid username or password',
      );
    }
    final cancelled = _Cancelled();
    return _fetch(feedUrl, credentials, validators, cancelled).timeout(
      _timeout,
      onTimeout: () {
        cancelled.value = true;
        cancelled.body?.cancel();
        throw const FeedFetchException(
          FeedFetchErrorKind.timeout,
          'the server took too long to answer',
        );
      },
    );
  }

  Future<FeedFetchResult> _fetch(
    Uri feedUrl,
    FeedCredentials? credentials,
    FeedValidators? validators,
    _Cancelled cancelled,
  ) async {
    final subscribedUrl = _withoutUserInfo(feedUrl);
    String? authorization = _basicAuth(credentials, feedUrl);

    var url = subscribedUrl;
    var redirects = 0;
    var allPermanent = true;

    while (true) {
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers['User-Agent'] = _userAgent;
      final auth = authorization;
      if (auth != null) request.headers['Authorization'] = auth;
      final etag = validators?.etag;
      if (etag != null) request.headers['If-None-Match'] = etag;
      final lastModified = validators?.lastModified;
      if (lastModified != null) {
        request.headers['If-Modified-Since'] = lastModified;
      }

      final http.StreamedResponse response;
      try {
        response = await _client.send(request);
      } on http.ClientException {
        throw _networkError();
      } on IOException {
        throw _networkError();
      }
      if (cancelled.value) {
        await _release(response);
        throw _networkError();
      }

      final status = response.statusCode;
      if (_isRedirect(status)) {
        await response.stream.listen((_) {}).cancel();
        final location = response.headers['location'];
        if (location == null) {
          throw FeedFetchException(
            FeedFetchErrorKind.httpStatus,
            'redirect without a Location header',
            statusCode: status,
          );
        }
        if (redirects >= _maxRedirects) {
          throw const FeedFetchException(
            FeedFetchErrorKind.tooManyRedirects,
            'too many redirects',
          );
        }
        redirects++;
        final Uri target;
        try {
          target = _withoutUserInfo(url.resolve(location));
        } on FormatException {
          throw const FeedFetchException(
            FeedFetchErrorKind.invalidUrl,
            'redirect to an invalid URL',
          );
        }
        _requireHttp(target, redirect: true);
        if (target.scheme != url.scheme ||
            target.host != url.host ||
            target.port != url.port) {
          authorization = null;
        }
        allPermanent = allPermanent && (status == 301 || status == 308);
        url = target;
        continue;
      }

      if (status == 304) {
        await response.stream.listen((_) {}).cancel();
        return const FeedNotModified();
      }
      if (status < 200 || status > 299) {
        await response.stream.listen((_) {}).cancel();
        throw _statusError(status);
      }

      final bytes = await _readBody(response, cancelled);
      if (cancelled.value) throw _networkError();
      final parsed = await _parseBody(
        bytes,
        response.headers['content-type'],
        subscribedUrl,
      );
      if (parsed == null) {
        throw const FeedFetchException(
          FeedFetchErrorKind.notAFeed,
          'the document is not an RSS feed',
        );
      }
      return FeedUpdated(
        podcast: parsed.podcast,
        validators: FeedValidators(
          etag: response.headers['etag'],
          lastModified: response.headers['last-modified'],
        ),
        movedTo: redirects > 0 && allPermanent ? url : null,
        bodyHash: parsed.bodyHash,
        searchNotes: parsed.searchNotes,
      );
    }
  }

  /// Decodes, hashes and parses [bytes]; null when the document is not a
  /// feed. A large body goes to an isolate so a big feed never blocks the UI
  /// isolate (S7); the work and its result are the same either way. Only the
  /// default parser runs there, created inside the worker: an injected parser
  /// may hold anything (closures, open handles) that cannot be sent, so it
  /// always runs in place. Only plain values cross: the bytes (moved, not
  /// copied), the content type and the URL in, the parsed podcast and the hash
  /// out. Any other error from the isolate surfaces unchanged.
  Future<_ParsedFeed?> _parseBody(
    List<int> bytes,
    String? contentType,
    Uri feedUrl,
  ) async {
    final parser = _parser;
    if (bytes.length < _isolateMinBytes ||
        !identical(parser, const FeedParser())) {
      return _parseFeed(parser, bytes, contentType, feedUrl);
    }
    final data = TransferableTypedData.fromList([Uint8List.fromList(bytes)]);
    return Isolate.run(
      () => _parseFeed(
        const FeedParser(),
        data.materialize().asUint8List(),
        contentType,
        feedUrl,
      ),
    );
  }

  Future<List<int>> _readBody(
    http.StreamedResponse response,
    _Cancelled state,
  ) async {
    final length = response.contentLength;
    if (length != null && length > _maxBytes) {
      await _release(response);
      throw _tooLarge();
    }
    final bytes = BytesBuilder(copy: false);
    final done = Completer<List<int>>();
    late final StreamSubscription<List<int>> subscription;
    subscription = response.stream.listen(
      (chunk) {
        bytes.add(chunk);
        if (bytes.length > _maxBytes && !done.isCompleted) {
          subscription.cancel();
          done.completeError(_tooLarge());
        }
      },
      onError: (Object error) {
        if (done.isCompleted) return;
        subscription.cancel();
        done.completeError(
          error is http.ClientException || error is IOException
              ? _networkError()
              : error,
        );
      },
      onDone: () {
        if (!done.isCompleted) done.complete(bytes.takeBytes());
      },
      cancelOnError: true,
    );
    state.body = subscription;
    return done.future;
  }

  /// Stops reading [response] so its connection can be released.
  static Future<void> _release(http.StreamedResponse response) =>
      response.stream.listen((_) {}).cancel();

  static FeedFetchException _tooLarge() => const FeedFetchException(
    FeedFetchErrorKind.tooLarge,
    'the feed is larger than the allowed size',
  );

  static FeedFetchException _networkError() => const FeedFetchException(
    FeedFetchErrorKind.network,
    'network error while downloading the feed',
  );

  static FeedFetchException _statusError(int status) => switch (status) {
    401 || 403 => FeedFetchException(
      FeedFetchErrorKind.unauthorized,
      'the server refused access to the feed',
      statusCode: status,
    ),
    404 || 410 => FeedFetchException(
      FeedFetchErrorKind.notFound,
      'the feed does not exist',
      statusCode: status,
    ),
    _ => FeedFetchException(
      FeedFetchErrorKind.httpStatus,
      'unexpected HTTP status $status',
      statusCode: status,
    ),
  };

  static bool _isRedirect(int status) => switch (status) {
    301 || 302 || 303 || 307 || 308 => true,
    _ => false,
  };

  static void _requireHttp(Uri url, {bool redirect = false}) {
    final scheme = url.scheme.toLowerCase();
    if ((scheme == 'http' || scheme == 'https') && url.host.isNotEmpty) return;
    throw FeedFetchException(
      FeedFetchErrorKind.invalidUrl,
      redirect
          ? 'redirect to a URL that is not http or https'
          : 'the feed URL must be http or https',
    );
  }

  /// Explicit [credentials] win over the userinfo of [url].
  static String? _basicAuth(FeedCredentials? credentials, Uri url) {
    final resolved = credentials ?? credentialsFromUserInfo(url);
    if (resolved == null) return null;
    final user = resolved.username;
    final password = resolved.password;
    return 'Basic ${base64.encode(utf8.encode('$user:$password'))}';
  }

  static Uri _withoutUserInfo(Uri url) {
    if (url.userInfo.isEmpty) return url;
    return Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
      path: url.path,
      query: url.hasQuery ? url.query : null,
      fragment: url.hasFragment ? url.fragment : null,
    );
  }
}

/// Charset from `Content-Type`, then the XML declaration, then UTF-8.
String _decodeBody(List<int> bytes, String? contentType) {
  var start = 0;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    start = 3;
  }
  final body = start == 0 ? bytes : bytes.sublist(start);

  var charset = contentType == null
      ? null
      : RegExp(
          r'charset\s*=\s*"?([^";\s]+)',
          caseSensitive: false,
        ).firstMatch(contentType)?.group(1);
  charset ??= RegExp(
    r'''^\s*<\?xml[^>]*?encoding\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(latin1.decode(body.take(200).toList()))?.group(1);

  return switch (charset?.toLowerCase()) {
    'iso-8859-1' || 'latin1' || 'windows-1252' => latin1.decode(body),
    _ => utf8.decode(body, allowMalformed: true),
  };
}

/// A parsed feed body, the SHA-256 of its bytes and the plain text of its
/// episode descriptions (see [FeedUpdated.searchNotes]).
class _ParsedFeed {
  const _ParsedFeed(this.podcast, this.bodyHash, this.searchNotes);

  final Podcast podcast;
  final String bodyHash;
  final Map<String, String> searchNotes;
}

/// The CPU-bound part of a fetch, run in place or in an isolate; null when
/// the document is not a feed.
_ParsedFeed? _parseFeed(
  FeedParser parser,
  List<int> bytes,
  String? contentType,
  Uri feedUrl,
) {
  try {
    final podcast = parser.parse(
      _decodeBody(bytes, contentType),
      feedUrl: feedUrl,
    );
    return _ParsedFeed(podcast, sha256.convert(bytes).toString(), {
      for (final e in podcast.episodes)
        if (e.description case final d? when d.isNotEmpty)
          d: plainTextFromHtml(d),
    });
  } on FeedFormatException {
    return null;
  }
}

/// Shared between a fetch and its timeout.
class _Cancelled {
  /// Set when the timeout fired; no further work should start.
  bool value = false;

  /// Body subscription being read, cancelled by the timeout.
  StreamSubscription<List<int>>? body;
}
