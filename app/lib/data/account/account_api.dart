import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/account_repository.dart';
import '../../domain/feed_submission.dart';
import '../../domain/sync.dart';
import '../api/generated/exports.dart';
import '../sync/sync_transport.dart';

/// The account and auth routes of our server (`/v1/auth/*`, `/v1/account`)
/// with the generated models. Every failure is an [AccountException]; nothing
/// from a request or an answer (email, code, token) is logged or put in an
/// exception.
///
/// Requests carry the app token and never follow redirects, so a redirect
/// cannot forward the token or a bearer token to another host.
class AccountApi implements SyncTransport, TranscriptTransport {
  AccountApi({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.appToken = '',
    this.timeout = const Duration(seconds: 10),
    this.syncTimeout = const Duration(seconds: 30),
    this.allowCleartext = false,
  });

  final Uri baseUrl;

  /// Sent as `X-App-Token` only when non-empty; never logged.
  final String appToken;
  final Duration timeout;

  /// The deadline of a sync request: it may carry up to 1 MiB.
  final Duration syncTimeout;

  /// Debug builds only (the caller decides): allows an `http` base URL, for a
  /// development server on the local network.
  final bool allowCleartext;
  final http.Client _client;
  final String _userAgent;

  /// Whether accounts may talk to [url]: credentials (codes, tokens, the app
  /// token) only travel over `https`, unless [allowCleartext].
  static bool isUsableBase(Uri? url, {bool allowCleartext = false}) {
    if (url == null || url.host.isEmpty) return false;
    return url.scheme == 'https' || (allowCleartext && url.scheme == 'http');
  }

  /// Identifies this API for the session it issues: scheme, host, port and
  /// path of [baseUrl] (lower-case host, default port made explicit). Tokens
  /// are only used with the API that issued them.
  String get origin {
    final scheme = baseUrl.scheme.toLowerCase();
    final port = baseUrl.hasPort
        ? baseUrl.port
        : (scheme == 'https' ? 443 : (scheme == 'http' ? 80 : 0));
    final path = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    return '$scheme://${baseUrl.host.toLowerCase()}:$port$path';
  }

  /// The message of `401 unauthorized` for a bearer route that refused the
  /// access token (`server/internal/httpapi/accounts.go`).
  static const bearerRefusedMessage = 'missing or invalid access token';

  /// The message of `401 unauthorized` from the app-token guard: a server or
  /// build configuration problem, not the user's session
  /// (`server/internal/httpapi/auth.go`).
  static const appTokenRefusedMessage = 'missing or invalid app token';

  /// The longest pause a sync `Retry-After` can ask for: a larger (or
  /// hostile) value waits this long.
  static const maxSyncRetryAfter = Duration(hours: 1);

  /// Used when a 429 has no usable `Retry-After`.
  static const defaultRetryAfter = Duration(seconds: 60);

  Future<void> requestCode(CodeRequest body) async {
    final response = await _send('POST', '/v1/auth/code', json: body.toJson());
    if (response.statusCode == 202) return;
    throw _failure(response, forCode: true);
  }

  Future<TokenResponse> token(TokenRequest body) =>
      _tokens('/v1/auth/token', body.toJson());

  Future<TokenResponse> refresh(RefreshRequest body) =>
      _tokens('/v1/auth/refresh', body.toJson());

  /// [timeout] replaces the default deadline of this call.
  Future<void> logout(String accessToken, {Duration? timeout}) async {
    final response = await _send(
      'POST',
      '/v1/auth/logout',
      bearer: accessToken,
      timeout: timeout,
    );
    if (response.statusCode == 204) return;
    throw _failure(response);
  }

  Future<void> deleteAccount(String accessToken) async {
    final response = await _send('DELETE', '/v1/account', bearer: accessToken);
    if (response.statusCode == 204) return;
    throw _failure(response, forBearer: true);
  }

  /// `POST /v1/sync`. Failures are [SyncException]s of a fixed kind; nothing
  /// of the request or the answer is put in them.
  @override
  Future<SyncResponse> sync(String accessToken, SyncRequest request) async {
    final http.Response response;
    try {
      response = await _send(
        'POST',
        '/v1/sync',
        json: request.toJson(),
        bearer: accessToken,
        timeout: syncTimeout,
      );
    } on AccountException catch (e) {
      throw SyncException(switch (e.kind) {
        AccountFailureKind.network => SyncFailureKind.network,
        AccountFailureKind.accountsUnavailable => SyncFailureKind.unavailable,
        _ => SyncFailureKind.unknown,
      });
    }
    if (response.statusCode == 200) {
      try {
        final json = jsonDecode(utf8.decode(response.bodyBytes));
        return decodeSyncResponse(json as Map<String, Object?>);
      } catch (_) {
        throw const SyncException(SyncFailureKind.unknown);
      }
    }
    final code = _errorCode(response);
    if (response.statusCode == 429) {
      throw SyncException(
        SyncFailureKind.rateLimited,
        retryAfter: _syncRetryAfter(response),
        statusCode: 429,
      );
    }
    throw SyncException(statusCode: response.statusCode, switch ((
      response.statusCode,
      code,
    )) {
      (400, 'invalid_cursor') => SyncFailureKind.invalidCursor,
      (400, _) => SyncFailureKind.invalidRequest,
      // The app-token guard answers with the same code as the bearer guard:
      // only its exact message says the session is fine and the server or
      // this build is misconfigured. Nothing refreshes or signs out for it.
      (401, 'unauthorized')
          when _errorMessage(response) == appTokenRefusedMessage =>
        SyncFailureKind.server,
      (401, _) => SyncFailureKind.unauthorized,
      (503, 'accounts_unavailable') => SyncFailureKind.unavailable,
      (>= 500, _) => SyncFailureKind.server,
      _ => SyncFailureKind.unknown,
    });
  }

  /// `PUT /v1/transcripts/{id}`. Failures are [SyncException]s of a fixed
  /// kind; the body and the answer are never put in them.
  @override
  Future<void> putTranscript(
    String accessToken,
    String id,
    String sha256,
    Uint8List gzipped,
  ) async {
    final response = await _transcriptSend(
      'PUT',
      id,
      accessToken,
      bytes: gzipped,
      headers: {'X-Sha256': sha256},
    );
    if (response.statusCode == 201 || response.statusCode == 204) return;
    throw _transcriptFailure(response);
  }

  /// `GET /v1/transcripts/{id}`.
  @override
  Future<({Uint8List gzipped, String? sha256})> getTranscript(
    String accessToken,
    String id,
  ) async {
    final response = await _transcriptSend('GET', id, accessToken);
    if (response.statusCode != 200) throw _transcriptFailure(response);
    return (gzipped: response.bodyBytes, sha256: response.headers['x-sha256']);
  }

  Future<http.Response> _transcriptSend(
    String method,
    String id,
    String accessToken, {
    List<int>? bytes,
    Map<String, String>? headers,
  }) async {
    try {
      return await _send(
        method,
        '/v1/transcripts/$id',
        bearer: accessToken,
        timeout: syncTimeout,
        bytes: bytes,
        headers: headers,
      );
    } on AccountException catch (e) {
      throw SyncException(switch (e.kind) {
        AccountFailureKind.network => SyncFailureKind.network,
        AccountFailureKind.accountsUnavailable => SyncFailureKind.unavailable,
        _ => SyncFailureKind.unknown,
      });
    }
  }

  SyncException _transcriptFailure(http.Response response) {
    final code = _errorCode(response);
    if (response.statusCode == 429) {
      return SyncException(
        SyncFailureKind.rateLimited,
        retryAfter: _syncRetryAfter(response),
        statusCode: 429,
      );
    }
    return SyncException(statusCode: response.statusCode, switch ((
      response.statusCode,
      code,
    )) {
      (413, 'quota_exceeded') => SyncFailureKind.quotaExceeded,
      (413, _) => SyncFailureKind.payloadTooLarge,
      (400, _) => SyncFailureKind.invalidRequest,
      (401, 'unauthorized')
          when _errorMessage(response) == appTokenRefusedMessage =>
        SyncFailureKind.server,
      (401, _) => SyncFailureKind.unauthorized,
      (404, _) => SyncFailureKind.notFound,
      // No blob storage (`transcripts_unavailable`) or no database.
      (503, 'transcripts_unavailable' || 'accounts_unavailable') =>
        SyncFailureKind.unavailable,
      (>= 500, _) => SyncFailureKind.server,
      _ => SyncFailureKind.unknown,
    });
  }

  /// `POST /v1/podcasts/submit`: asks the server to add [feedUrl] to Podcast
  /// Index. Any other answer (503 `submission_unavailable`, 429, ...) is an
  /// [AccountException]; the URL is never put in one.
  Future<SubmitResult> submitPodcast(String accessToken, String feedUrl) async {
    final response = await _send(
      'POST',
      '/v1/podcasts/submit',
      json: SubmitPodcastRequest(feedUrl: feedUrl).toJson(),
      bearer: accessToken,
    );
    if (response.statusCode != 200) throw _failure(response, forBearer: true);
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return switch (SubmitPodcastResponse.fromJson(
        json as Map<String, Object?>,
      ).status) {
        SubmitPodcastResponseStatus.known => SubmitResult.known,
        SubmitPodcastResponseStatus.submitted => SubmitResult.submitted,
      };
    } catch (_) {
      throw const AccountException(AccountFailureKind.unknown);
    }
  }

  Future<TokenResponse> _tokens(String path, Map<String, Object?> body) async {
    final response = await _send('POST', path, json: body);
    if (response.statusCode != 200) {
      throw _failure(
        response,
        forToken: path == '/v1/auth/token',
        forRefresh: path == '/v1/auth/refresh',
      );
    }
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return TokenResponse.fromJson(json as Map<String, Object?>);
    } catch (_) {
      throw const AccountException(AccountFailureKind.unknown);
    }
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, Object?>? json,
    String? bearer,
    Duration? timeout,
    List<int>? bytes,
    Map<String, String>? headers,
  }) async {
    if (!isUsableBase(baseUrl, allowCleartext: allowCleartext)) {
      throw const AccountException(AccountFailureKind.accountsUnavailable);
    }
    final prefix = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    final request = http.Request(method, baseUrl.replace(path: '$prefix$path'))
      ..followRedirects = false
      ..headers.addAll({
        'User-Agent': _userAgent,
        'Accept': 'application/json',
        if (appToken.isNotEmpty) 'X-App-Token': appToken,
        if (bearer != null) 'Authorization': 'Bearer $bearer',
        ...?headers,
      });
    if (bytes != null) {
      request.headers['Content-Type'] = 'application/octet-stream';
      request.bodyBytes = bytes;
    }
    if (json != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(json);
    }
    try {
      // One deadline for headers and body together.
      return await Future(() async {
        final streamed = await _client.send(request);
        return http.Response.fromStream(streamed);
      }).timeout(timeout ?? this.timeout);
    } on TimeoutException {
      throw const AccountException(AccountFailureKind.network);
    } on http.ClientException {
      throw const AccountException(AccountFailureKind.network);
    } on IOException {
      throw const AccountException(AccountFailureKind.network);
    }
  }

  /// Maps an unexpected answer to a failure by status and error code. The
  /// message of the server is not used.
  AccountException _failure(
    http.Response response, {
    bool forCode = false,
    bool forToken = false,
    bool forBearer = false,
    bool forRefresh = false,
  }) {
    final code = _errorCode(response);
    switch ((response.statusCode, code)) {
      case (400, 'invalid_request') when forCode:
        return const AccountException(AccountFailureKind.invalidEmail);
      case (400, 'invalid_request') when forToken:
        return const AccountException(AccountFailureKind.invalidRequest);
      case (400, 'invalid_code'):
        return const AccountException(AccountFailureKind.invalidCode);
      case (400, 'code_expired'):
        return const AccountException(AccountFailureKind.codeExpired);
      case (429, 'too_many_attempts'):
        return const AccountException(AccountFailureKind.tooManyAttempts);
      case (429, 'login_mail_limit'):
        return const AccountException(AccountFailureKind.loginMailLimit);
      // Any 429 is a rate limit, whatever its body says.
      case (429, _):
        return AccountException(
          AccountFailureKind.rateLimited,
          retryAfter: _retryAfter(response),
        );
      case (503, 'mail_unavailable'):
        return const AccountException(AccountFailureKind.mailUnavailable);
      case (503, 'accounts_unavailable'):
        return const AccountException(AccountFailureKind.accountsUnavailable);
      case (503, 'mail_failed'):
      // 502: servers before mail failures moved to 503 (Cloudflare replaces
      // 502 bodies, so the code would never reach the app behind it).
      case (502, 'mail_failed'):
        return const AccountException(AccountFailureKind.mailFailed);
      // The refresh call only: the same envelope on another route says
      // nothing about the session.
      case (401, 'invalid_refresh_token') when forRefresh:
        return const AccountException(AccountFailureKind.notSignedIn);
      // A bearer route that refuses the access token: the session is gone.
      // Only the server's exact message for a missing or invalid access
      // token: other 401s (the app-token guard has the same code and its own
      // message) say nothing about the session, or an account being gone.
      case (401, 'unauthorized') when forBearer:
        return _errorMessage(response) == bearerRefusedMessage
            ? const AccountException(AccountFailureKind.notSignedIn)
            : const AccountException(AccountFailureKind.invalidRequest);
      default:
        return const AccountException(AccountFailureKind.unknown);
    }
  }

  static String? _errorCode(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return ErrorResponse.fromJson(json as Map<String, Object?>).error.code;
    } catch (_) {
      return null;
    }
  }

  static String _errorMessage(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return ErrorResponse.fromJson(json as Map<String, Object?>).error.message;
    } catch (_) {
      return '';
    }
  }

  /// [_retryAfter] capped at [maxSyncRetryAfter]; a number too large for an
  /// integer is capped too.
  static Duration _syncRetryAfter(http.Response response) {
    final raw = response.headers['retry-after']?.trim() ?? '';
    if (RegExp(r'^0*[1-9][0-9]{9,}$').hasMatch(raw)) return maxSyncRetryAfter;
    final asked = _retryAfter(response);
    return asked > maxSyncRetryAfter ? maxSyncRetryAfter : asked;
  }

  /// `Retry-After` (RFC 9110): whole seconds (zero-padded and surrounding
  /// whitespace accepted) or an HTTP-date, which is the wait from now (a date
  /// is wall-clock by nature: only this one-time conversion uses it). Anything
  /// else, zero, or a date already past is [defaultRetryAfter].
  static Duration _retryAfter(http.Response response) {
    final raw = response.headers['retry-after']?.trim() ?? '';
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      return seconds < 1 ? defaultRetryAfter : Duration(seconds: seconds);
    }
    try {
      final wait = HttpDate.parse(raw).difference(DateTime.now());
      final whole = Duration(seconds: (wait.inMilliseconds / 1000).ceil());
      return whole < const Duration(seconds: 1) ? defaultRetryAfter : whole;
    } catch (_) {
      return defaultRetryAfter;
    }
  }
}
