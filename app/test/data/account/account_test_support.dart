import 'dart:convert';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/data/account/auth_session.dart';
import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/account/server_account_repository.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/account_token_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_account_token_store.dart';

final epoch = DateTime.utc(2026, 11, 20, 12);

Map<String, Object?> tokenJson({
  String access = 'access-1',
  String refresh = 'refresh-1',
  DateTime? expires,
  String email = 'ana@example.com',
}) => {
  'access_token': access,
  'access_expires_at': (expires ?? epoch.add(const Duration(hours: 1)))
      .toIso8601String(),
  'refresh_token': refresh,
  'user': {'id': 'u1', 'email': email, 'created_at': epoch.toIso8601String()},
};

http.Response jsonResponse(
  int status,
  Object? body, {
  Map<String, String> headers = const {},
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json', ...headers},
);

http.Response errorResponse(
  int status,
  String code, {
  Map<String, String> headers = const {},
}) => jsonResponse(status, {
  'error': {'code': code, 'message': 'x'},
}, headers: headers);

/// Stands for "the origin of the [Harness]'s API", so existing sessions of
/// the tests are bound to it without naming it.
const harnessOrigin = '@harness';

StoredSession storedSession({
  String access = 'access-1',
  String refresh = 'refresh-1',
  DateTime? expires,
  String email = 'ana@example.com',
  String origin = harnessOrigin,
}) => StoredSession(
  origin: origin,
  accessToken: access,
  accessExpiresAt: expires ?? epoch.add(const Duration(hours: 1)),
  refreshToken: refresh,
  userId: 'u1',
  email: email,
);

class Harness {
  Harness(
    MockClient client, {
    StoredSession? session,
    Duration timeout = const Duration(seconds: 10),
    String appToken = 'fake-app-token',
    String baseUrl = 'https://10.0.0.2:8080',
    Duration logoutTimeout = const Duration(seconds: 3),
    FakeAccountTokenStore? store,
  }) : now = epoch,
       store = store ?? FakeAccountTokenStore(session) {
    api = AccountApi(
      baseUrl: Uri.parse(baseUrl),
      client: client,
      userAgent: 'BlackholeCast/test',
      appToken: appToken,
      timeout: timeout,
    );
    if (this.store.session?.origin == harnessOrigin) {
      this.store.session = this.store.session!.withOrigin(api.origin);
    }
    auth = AuthSession(api: api, store: this.store, now: () => now);
    repository = ServerAccountRepository(
      api: api,
      session: auth,
      deviceName: 'Android',
      logoutTimeout: logoutTimeout,
    );
  }

  final FakeAccountTokenStore store;
  DateTime now;
  late final AccountApi api;
  late final AuthSession auth;
  late final ServerAccountRepository repository;
}

Future<AccountFailureKind> failureOf(Future<Object?> Function() action) async {
  try {
    await action();
  } on AccountException catch (e) {
    return e.kind;
  }
  throw StateError('expected AccountException');
}

Future<AccountException> exceptionOf(Future<Object?> Function() action) async {
  try {
    await action();
  } on AccountException catch (e) {
    return e;
  }
  throw StateError('expected AccountException');
}

/// The 401 of a bearer route for a missing or invalid access token (the
/// server's exact message).
http.Response bearer401() => jsonResponse(401, {
  'error': {
    'code': 'unauthorized',
    'message': 'missing or invalid access token',
  },
});

/// The 401 of the app-token guard: the same code, its own message.
http.Response appToken401() => jsonResponse(401, {
  'error': {'code': 'unauthorized', 'message': 'missing or invalid app token'},
});

/// A sign-in answer as the model the session stores.
TokenResponse tokenResponse({
  String access = 'access-2',
  String refresh = 'refresh-2',
}) => TokenResponse.fromJson(tokenJson(access: access, refresh: refresh));
