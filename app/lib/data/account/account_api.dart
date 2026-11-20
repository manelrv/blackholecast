import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/account_repository.dart';
import '../api/generated/exports.dart';

/// The account and auth routes of our server (`/v1/auth/*`, `/v1/account`)
/// with the generated models. Every failure is an [AccountException]; nothing
/// from a request or an answer (email, code, token) is logged or put in an
/// exception.
///
/// Requests carry the app token and never follow redirects, so a redirect
/// cannot forward the token or a bearer token to another host.
class AccountApi {
  AccountApi({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.appToken = '',
    this.timeout = const Duration(seconds: 10),
    this.allowCleartext = false,
  });

  final Uri baseUrl;

  /// Sent as `X-App-Token` only when non-empty; never logged.
  final String appToken;
  final Duration timeout;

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

  Future<void> logout(String accessToken) async {
    final response = await _send(
      'POST',
      '/v1/auth/logout',
      bearer: accessToken,
    );
    if (response.statusCode == 204) return;
    throw _failure(response);
  }

  Future<void> deleteAccount(String accessToken) async {
    final response = await _send('DELETE', '/v1/account', bearer: accessToken);
    if (response.statusCode == 204) return;
    throw _failure(response);
  }

  Future<TokenResponse> _tokens(String path, Map<String, Object?> body) async {
    final response = await _send('POST', path, json: body);
    if (response.statusCode != 200) {
      throw _failure(response, forToken: path == '/v1/auth/token');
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
      });
    if (json != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(json);
    }
    try {
      // One deadline for headers and body together.
      return await Future(() async {
        final streamed = await _client.send(request);
        return http.Response.fromStream(streamed);
      }).timeout(timeout);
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
      case (401, 'invalid_refresh_token'):
        return const AccountException(AccountFailureKind.notSignedIn);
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

  static Duration _retryAfter(http.Response response) {
    final seconds = int.tryParse(response.headers['retry-after']?.trim() ?? '');
    if (seconds == null || seconds < 1) return defaultRetryAfter;
    return Duration(seconds: seconds);
  }
}
