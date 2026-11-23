import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Credentials for one origin: [header] (a full `Authorization` value) is sent
/// only to URLs whose scheme, host and port are those of [origin], and never
/// again once a redirect has left that origin.
class CompanionAuth {
  const CompanionAuth({required this.origin, required this.header});

  final Uri origin;
  final String header;

  bool covers(Uri url) => _sameOrigin(url, origin);

  /// Never prints the secret.
  @override
  String toString() => 'CompanionAuth(origin: $origin, header: ***)';
}

/// A successful reply: one of the accepted statuses, the whole body.
class CompanionResponse {
  const CompanionResponse(this.status, this.bytes, this.headers);

  final int status;
  final Uint8List bytes;

  /// Header names in lower case.
  final Map<String, String> headers;
}

/// Small, bounded HTTP reads for the files that go with an episode (chapters
/// now, transcripts later): not feeds and not audio.
///
/// - Only `http` and `https` URLs with a host and no userinfo.
/// - Every request carries the app User-Agent.
/// - Redirects are followed manually, up to [maxRedirects] hops, each one
///   checked the same way.
/// - [CompanionAuth] reaches only its own origin; a redirect that leaves the
///   origin drops it for the rest of the chain.
/// - At most `maxBytes` are read (a larger declared length or stream gives
///   nothing); the whole request is limited to [timeout].
///
/// The deadline aborts a request that is still waiting for headers (every
/// hop carries the abort trigger), and cancels a body that is being read.
///
/// Nothing here throws: every failure is a null result, as these files are
/// optional.
class CompanionHttp {
  CompanionHttp({
    required this._client,
    required this._userAgent,
    this._timeout = const Duration(seconds: 15),
    this._maxRedirects = 5,
  });

  final http.Client _client;
  final String _userAgent;
  final Duration _timeout;
  final int _maxRedirects;

  /// GETs [url]. With [range] (a `Range` header value) the server is asked for
  /// a slice. Returns null unless the final status is in [accept].
  Future<CompanionResponse?> get(
    Uri url, {
    required int maxBytes,
    Set<int> accept = const {200},
    String? range,
    CompanionAuth? auth,
  }) async {
    final state = _State();
    try {
      return await _get(url, maxBytes, accept, range, auth, state).timeout(
        _timeout,
        onTimeout: () {
          state.cancelled = true;
          // Aborts a request still waiting for its headers (any hop) and
          // stops reading a body that is being received.
          if (!state.abort.isCompleted) state.abort.complete();
          unawaited(state.body?.cancel());
          return null;
        },
      );
    } catch (_) {
      return null;
    }
  }

  Future<CompanionResponse?> _get(
    Uri start,
    int maxBytes,
    Set<int> accept,
    String? range,
    CompanionAuth? auth,
    _State state,
  ) async {
    var url = start;
    var credentials = auth;
    for (var hop = 0; ; hop++) {
      if (!_isHttp(url)) return null;
      final request =
          http.AbortableRequest('GET', url, abortTrigger: state.abort.future)
            ..followRedirects = false
            ..headers['User-Agent'] = _userAgent;
      if (range != null) request.headers['Range'] = range;
      if (credentials != null && credentials.covers(url)) {
        request.headers['Authorization'] = credentials.header;
      }
      final response = await _client.send(request);
      if (state.cancelled) {
        await _drop(response);
        return null;
      }
      final status = response.statusCode;
      if (const {301, 302, 303, 307, 308}.contains(status)) {
        await _drop(response);
        final location = response.headers['location'];
        if (location == null || hop >= _maxRedirects) return null;
        final next = url.resolve(location);
        if (credentials != null && !credentials.covers(next)) {
          // Left the origin the credentials are for: they stay behind.
          credentials = null;
        }
        url = next;
        continue;
      }
      if (!accept.contains(status)) {
        await _drop(response);
        return null;
      }
      final length = response.contentLength;
      if (length != null && length > maxBytes) {
        await _drop(response);
        return null;
      }
      final bytes = await _read(response, maxBytes, state);
      if (bytes == null || state.cancelled) return null;
      return CompanionResponse(status, bytes, {
        for (final e in response.headers.entries) e.key.toLowerCase(): e.value,
      });
    }
  }

  Future<Uint8List?> _read(
    http.StreamedResponse response,
    int maxBytes,
    _State state,
  ) {
    final bytes = BytesBuilder(copy: false);
    final done = Completer<Uint8List?>();
    late final StreamSubscription<List<int>> subscription;
    subscription = response.stream.listen(
      (chunk) {
        bytes.add(chunk);
        if (bytes.length > maxBytes && !done.isCompleted) {
          subscription.cancel();
          done.complete(null);
        }
      },
      onError: (Object _) {
        if (done.isCompleted) return;
        subscription.cancel();
        done.complete(null);
      },
      onDone: () {
        if (!done.isCompleted) done.complete(bytes.takeBytes());
      },
      cancelOnError: true,
    );
    state.body = subscription;
    return done.future;
  }

  static Future<void> _drop(http.StreamedResponse response) async {
    try {
      await response.stream.listen((_) {}).cancel();
    } on IOException {
      // Nothing left to release.
    }
  }

  static bool _isHttp(Uri url) {
    final scheme = url.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty;
  }
}

class _State {
  var cancelled = false;

  /// Completed by the deadline; every request of the chain listens to it.
  final abort = Completer<void>();
  StreamSubscription<List<int>>? body;
}

bool _sameOrigin(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    a.port == b.port;
