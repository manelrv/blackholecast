import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/feed_discovery.dart';
import 'feed_fetcher.dart';

/// Finds the feed(s) of a web page URL (S2).
///
/// Known iVoox podcast pages are answered without a request. Any other page is
/// downloaded (GET, `User-Agent` only: no cookies, no credentials, URL userinfo
/// dropped), at most [maxBytes] of it is read, redirects are followed manually
/// up to [maxRedirects] and only to http(s), then [FeedDiscovery] reads it.
/// Failures are [FeedFetchException]s with fixed messages.
class FeedPageFinder {
  FeedPageFinder({
    required this._client,
    required this._userAgent,
    this._timeout = const Duration(seconds: 20),
    this._maxBytes = 2 * 1024 * 1024,
    this._maxRedirects = 5,
  });

  final http.Client _client;
  final String _userAgent;
  final Duration _timeout;
  final int _maxBytes;
  final int _maxRedirects;

  /// Feed URLs of [page], best first; empty when none was found.
  Future<List<Uri>> find(Uri page) async {
    _requireHttp(page, redirect: false);
    final known = FeedDiscovery.knownFeed(page);
    if (known != null) return [known];
    final cancelled = _Stop();
    final fetched = await _download(page, cancelled).timeout(
      _timeout,
      onTimeout: () {
        cancelled.stop();
        throw const FeedFetchException(
          FeedFetchErrorKind.timeout,
          'the server took too long to answer',
        );
      },
    );
    return FeedDiscovery.fromHtml(fetched.url, fetched.html);
  }

  Future<({Uri url, String html})> _download(Uri page, _Stop stop) async {
    var url = Uri(
      scheme: page.scheme,
      host: page.host,
      port: page.hasPort ? page.port : null,
      path: page.path,
      query: page.hasQuery ? page.query : null,
    );
    var redirects = 0;
    while (true) {
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers['User-Agent'] = _userAgent
        ..headers['Accept'] = 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.5';
      final http.StreamedResponse response;
      try {
        response = await _client.send(request);
      } on http.ClientException {
        throw _network();
      } on IOException {
        throw _network();
      }
      final status = response.statusCode;
      if ({301, 302, 303, 307, 308}.contains(status)) {
        _release(response);
        final location = response.headers['location'];
        if (location == null) {
          throw FeedFetchException(
            FeedFetchErrorKind.httpStatus,
            'redirect without a Location header',
            statusCode: status,
          );
        }
        if (redirects++ >= _maxRedirects) {
          throw const FeedFetchException(
            FeedFetchErrorKind.tooManyRedirects,
            'too many redirects',
          );
        }
        try {
          url = url.resolve(location).replace(userInfo: '');
        } on FormatException {
          throw const FeedFetchException(
            FeedFetchErrorKind.invalidUrl,
            'redirect to an invalid URL',
          );
        }
        _requireHttp(url, redirect: true);
        continue;
      }
      if (status < 200 || status > 299) {
        _release(response);
        throw switch (status) {
          404 || 410 => FeedFetchException(
            FeedFetchErrorKind.notFound,
            'the page does not exist',
            statusCode: status,
          ),
          401 || 403 => FeedFetchException(
            FeedFetchErrorKind.unauthorized,
            'the server refused access to the page',
            statusCode: status,
          ),
          _ => FeedFetchException(
            FeedFetchErrorKind.httpStatus,
            'unexpected HTTP status $status',
            statusCode: status,
          ),
        };
      }
      final bytes = await _read(response, stop);
      return (url: url, html: utf8.decode(bytes, allowMalformed: true));
    }
  }

  /// Stops reading [response] so its connection can be released; not awaited:
  /// the answer is already known.
  static void _release(http.StreamedResponse response) =>
      unawaited(response.stream.listen((_) {}).cancel());

  /// Reads at most [_maxBytes] and stops the transfer there.
  Future<List<int>> _read(http.StreamedResponse response, _Stop stop) {
    final bytes = BytesBuilder(copy: false);
    final done = Completer<List<int>>();
    late final StreamSubscription<List<int>> subscription;
    void finish() {
      if (!done.isCompleted) done.complete(bytes.takeBytes());
    }

    subscription = response.stream.listen(
      (chunk) {
        final room = _maxBytes - bytes.length;
        if (chunk.length >= room) {
          bytes.add(chunk.sublist(0, room));
          subscription.cancel();
          finish();
        } else {
          bytes.add(chunk);
        }
      },
      onError: (Object error) {
        if (done.isCompleted) return;
        subscription.cancel();
        done.completeError(
          error is http.ClientException || error is IOException
              ? _network()
              : error,
        );
      },
      onDone: finish,
      cancelOnError: true,
    );
    stop.body = subscription;
    return done.future;
  }

  static FeedFetchException _network() => const FeedFetchException(
    FeedFetchErrorKind.network,
    'network error while downloading the page',
  );

  static void _requireHttp(Uri url, {required bool redirect}) {
    final scheme = url.scheme.toLowerCase();
    if ((scheme == 'http' || scheme == 'https') && url.host.isNotEmpty) return;
    throw FeedFetchException(
      FeedFetchErrorKind.invalidUrl,
      redirect
          ? 'redirect to a URL that is not http or https'
          : 'the URL must be http or https',
    );
  }
}

class _Stop {
  StreamSubscription<List<int>>? body;
  void stop() => body?.cancel();
}
