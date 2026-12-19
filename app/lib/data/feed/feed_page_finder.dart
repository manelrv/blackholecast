import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/feed_discovery.dart';
import 'feed_fetcher.dart';

/// Finds the feed(s) of a web page URL (S2).
///
/// An iVoox podcast is resolved with [resolveIvoox]. Any other page is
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
    this._resolveTimeout = const Duration(seconds: 8),
  });

  final http.Client _client;
  final String _userAgent;
  final Duration _timeout;
  final int _maxBytes;
  final int _maxRedirects;
  final Duration _resolveTimeout;

  /// Feed URLs of [page], best first; empty when none was found. An iVoox
  /// podcast (page or episode page) ends on [resolveIvoox].
  Future<List<Uri>> find(Uri page) async {
    _requireHttp(page, redirect: false);
    final known = FeedDiscovery.knownFeed(page);
    if (known != null) return [await resolveIvoox(known)];
    final fetched = await _get(page, _timeout);
    final feeds = FeedDiscovery.fromHtml(fetched.url, fetched.html);
    return [for (final feed in feeds) await resolveIvoox(feed)];
  }

  /// The iVoox mirror feed of the podcast an iVoox episode [page] belongs to
  /// (its structured data names it, never the related podcasts the page
  /// links), or null when the page is not an episode page after its redirects
  /// or names no podcast. The only request is the page; the feed is not read
  /// and no other page is asked (unlike [find], the mirror is not swapped for
  /// the show's own feed, whose items do not carry iVoox ids). Throws
  /// [FeedFetchException] when the page cannot be downloaded.
  ///
  /// The page and every redirect must be `https` on [hosts]; one outside them
  /// is refused before a request is sent to it.
  Future<Uri?> ivooxEpisodeFeed(Uri page, {required Set<String> hosts}) async {
    _requireHttp(page, redirect: false);
    final fetched = await _get(page, _timeout, hosts);
    if (!FeedDiscovery.isIvooxEpisode(fetched.url)) return null;
    return FeedDiscovery.fromHtml(fetched.url, fetched.html).firstOrNull;
  }

  /// The feed to follow for an iVoox podcast named by a page URL or a
  /// `feed_fg` mirror feed URL: the `webFeed` of the podcast's page when it is
  /// outside iVoox (iVoox's own feed can lag years behind). When the page
  /// cannot be read, names no such feed or the wait exceeds the short resolve
  /// timeout, the iVoox feed is kept. Any other URL is returned as is, with no
  /// request. Never throws.
  Future<Uri> resolveIvoox(Uri url) async =>
      (await resolveIvooxChecked(url)).feed;

  /// Like [resolveIvoox], and says whether the show is identified:
  /// [confirmed] is true only when the podcast's page was read and declared a
  /// `webFeed`, which is outside iVoox (then it is [feed]) or is the iVoox
  /// mirror itself (then the mirror is the show's feed). When the page cannot
  /// be read (or, with [hosts], sent the request off iVoox) or declares no
  /// feed, [feed] is only the fallback and the show may well have another
  /// feed. With [hosts] the page and its redirects must be `https` on them.
  /// Never throws.
  Future<({Uri feed, bool confirmed})> resolveIvooxChecked(
    Uri url, {
    Set<String>? hosts,
  }) async {
    final id = FeedDiscovery.ivooxPodcastId(url);
    if (id == null) return (feed: url, confirmed: true);
    final fallback = FeedDiscovery.knownFeed(url) ?? url;
    try {
      final page = await _get(
        FeedDiscovery.ivooxPage(id),
        _resolveTimeout,
        hosts,
      );
      // The first external feed anywhere on the page; only when there is none
      // does a declaration of the mirror itself confirm the mirror.
      final external = FeedDiscovery.webFeed(page.html);
      if (external != null) return (feed: external, confirmed: true);
      return (
        feed: fallback,
        confirmed: FeedDiscovery.declaredWebFeeds(page.html).contains(fallback),
      );
    } on Exception {
      return (feed: fallback, confirmed: false);
    }
  }

  Future<({Uri url, String html})> _get(
    Uri page,
    Duration timeout, [
    Set<String>? hosts,
  ]) {
    final cancelled = _Stop();
    return _download(page, cancelled, hosts).timeout(
      timeout,
      onTimeout: () {
        cancelled.stop();
        throw const FeedFetchException(
          FeedFetchErrorKind.timeout,
          'the server took too long to answer',
        );
      },
    );
  }

  Future<({Uri url, String html})> _download(
    Uri page,
    _Stop stop,
    Set<String>? hosts,
  ) async {
    if (hosts != null) requireHttpsHost(page, hosts);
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
      // The wait ran out while the request was in flight: nothing more is
      // sent (no redirect is followed after the timeout).
      if (stop.stopped) {
        _release(response);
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
        if (hosts != null) requireHttpsHost(url, hosts);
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
  bool stopped = false;
  void stop() {
    stopped = true;
    body?.cancel();
  }
}
