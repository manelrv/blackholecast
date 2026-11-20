import 'dart:convert';

import 'package:blackholecast/data/account/account_api.dart';
import 'package:blackholecast/data/account/auth_session.dart';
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

StoredSession storedSession({
  String access = 'access-1',
  String refresh = 'refresh-1',
  DateTime? expires,
  String email = 'ana@example.com',
}) => StoredSession(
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
  }) : store = FakeAccountTokenStore(session),
       now = epoch {
    api = AccountApi(
      baseUrl: Uri.parse(baseUrl),
      client: client,
      userAgent: 'BlackholeCast/test',
      appToken: appToken,
      timeout: timeout,
    );
    auth = AuthSession(api: api, store: store, now: () => now);
    repository = ServerAccountRepository(
      api: api,
      session: auth,
      deviceName: 'Android',
    );
  }

  final FakeAccountTokenStore store;
  DateTime now;
  late final AccountApi api;
  late final AuthSession auth;
  late final ServerAccountRepository repository;
}

Future<AccountFailureKind> failureOf(Future<void> Function() action) async {
  try {
    await action();
  } on AccountException catch (e) {
    return e.kind;
  }
  throw StateError('expected AccountException');
}

Future<AccountException> exceptionOf(Future<void> Function() action) async {
  try {
    await action();
  } on AccountException catch (e) {
    return e;
  }
  throw StateError('expected AccountException');
}
