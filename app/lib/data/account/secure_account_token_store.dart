import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/account_token_store.dart';
import '../credentials/keychain_storage.dart';

/// The account session in the platform keychain, under the key
/// `account:session` (feed logins use `feed_credentials:`): one JSON value
/// with both tokens, the access expiry, the user and the API origin they
/// belong to, so it is written and
/// deleted as a unit.
class SecureAccountTokenStore implements AccountTokenStore {
  const SecureAccountTokenStore([this._storage = keychainStorage]);

  static const _key = 'account:session';
  static const _discardedKey = 'account:discarded';

  final FlutterSecureStorage _storage;

  /// The underlying storage, for tests.
  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  @override
  Future<StoredSession?> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final access = json['a'];
      final expires = json['x'];
      final refresh = json['r'];
      final userId = json['i'];
      final email = json['e'];
      final origin = json['o'];
      if (access is! String ||
          expires is! int ||
          refresh is! String ||
          userId is! String ||
          email is! String) {
        return null;
      }
      return StoredSession(
        accessToken: access,
        accessExpiresAt: DateTime.fromMillisecondsSinceEpoch(
          expires,
          isUtc: true,
        ),
        refreshToken: refresh,
        userId: userId,
        email: email,
        // Absent in values written before the origin was recorded.
        origin: origin is String ? origin : '',
      );
    } on FormatException {
      return null; // Not a session we wrote: treated as none.
    }
  }

  @override
  Future<void> write(StoredSession session) => _storage.write(
    key: _key,
    value: jsonEncode({
      'a': session.accessToken,
      'x': session.accessExpiresAt.millisecondsSinceEpoch,
      'r': session.refreshToken,
      'i': session.userId,
      'e': session.email,
      'o': session.origin,
    }),
  );

  @override
  Future<void> clear() => _storage.delete(key: _key);

  @override
  Future<String?> readDiscarded() => _storage.read(key: _discardedKey);

  @override
  Future<void> writeDiscarded(String? refreshToken) => refreshToken == null
      ? _storage.delete(key: _discardedKey)
      : _storage.write(key: _discardedKey, value: refreshToken);
}
