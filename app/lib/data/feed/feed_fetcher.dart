import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/podcast.dart';
import 'feed_parser.dart';

/// Username and password for HTTP basic authentication.
class FeedCredentials {
  const FeedCredentials({required this.username, required this.password});

  final String username;
  final String password;

  /// Never prints the username or the password: tokens are often passed as
  /// the username.
  @override
  String toString() => 'FeedCredentials(username: ***, password: ***)';
}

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
  });

  /// Parsed feed. [Podcast.feedUrl] is the URL requested, without userinfo.
  final Podcast podcast;

  /// Validators from the response, to store for the next fetch.
  final FeedValidators validators;

  /// Final URL when every redirect on the way was permanent (301/308);
  /// null otherwise.
  final Uri? movedTo;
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
  });

  final http.Client _client;
  final String _userAgent;
  final FeedParser _parser;
  final Duration _timeout;
  final int _maxBytes;
  final int _maxRedirects;

  /// Fetches and parses [feedUrl].
  ///
  /// Throws [FeedFetchException] on every failure.
  Future<FeedFetchResult> fetch(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedValidators? validators,
  }) async {
    _requireHttp(feedUrl);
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
      final Podcast podcast;
      try {
        podcast = _parser.parse(
          _decode(bytes, response.headers['content-type']),
          feedUrl: subscribedUrl,
        );
      } on FeedFormatException {
        throw const FeedFetchException(
          FeedFetchErrorKind.notAFeed,
          'the document is not an RSS feed',
        );
      }
      return FeedUpdated(
        podcast: podcast,
        validators: FeedValidators(
          etag: response.headers['etag'],
          lastModified: response.headers['last-modified'],
        ),
        movedTo: redirects > 0 && allPermanent ? url : null,
      );
    }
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
    String? user;
    String? password;
    if (credentials != null) {
      user = credentials.username;
      password = credentials.password;
    } else if (url.userInfo.isNotEmpty) {
      final separator = url.userInfo.indexOf(':');
      final raw = separator < 0
          ? url.userInfo
          : url.userInfo.substring(0, separator);
      final rawPassword = separator < 0
          ? ''
          : url.userInfo.substring(separator + 1);
      user = Uri.decodeComponent(raw);
      password = Uri.decodeComponent(rawPassword);
    }
    if (user == null) return null;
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

  /// Charset from `Content-Type`, then the XML declaration, then UTF-8.
  static String _decode(List<int> bytes, String? contentType) {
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
}

/// Shared between a fetch and its timeout.
class _Cancelled {
  /// Set when the timeout fired; no further work should start.
  bool value = false;

  /// Body subscription being read, cancelled by the timeout.
  StreamSubscription<List<int>>? body;
}
