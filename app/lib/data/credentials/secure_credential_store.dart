import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../domain/credential_store.dart';
import '../../domain/feed_credentials.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;

/// Feed credentials in the platform keychain (iOS Keychain, Android
/// Keystore-backed storage) through `flutter_secure_storage`.
///
/// One entry per feed: key `feed_credentials:<normalized feed URL>`, value
/// `{"u": username, "p": password}`. On iOS the entry is readable after the
/// first unlock, because background refresh runs while the phone is locked.
class SecureCredentialStore implements CredentialStore {
  const SecureCredentialStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    ),
  ]);

  final FlutterSecureStorage _storage;

  static String _key(Uri feedUrl) =>
      'feed_credentials:${normalizeFeedUrl(feedUrl)}';

  @override
  Future<FeedCredentials?> read(Uri feedUrl) async {
    try {
      final raw = await _storage.read(key: _key(feedUrl));
      if (raw == null) return null;
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final user = json['u'];
      final password = json['p'];
      if (user is! String || password is! String) return null;
      return FeedCredentials(username: user, password: password);
    } catch (_) {
      // Unparsable value, or a platform error (locked or broken keychain):
      // no credentials. Write and delete may throw; callers handle that.
      return null;
    }
  }

  @override
  Future<void> write(Uri feedUrl, FeedCredentials credentials) =>
      _storage.write(
        key: _key(feedUrl),
        value: jsonEncode({
          'u': credentials.username,
          'p': credentials.password,
        }),
      );

  @override
  Future<void> delete(Uri feedUrl) => _storage.delete(key: _key(feedUrl));
}
