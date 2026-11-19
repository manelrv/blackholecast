import 'feed_credentials.dart';

/// Where the username and password of private feeds are kept (the platform
/// keychain / keystore in production), keyed by the normalized feed URL
/// (`normalizeFeedUrl`).
abstract interface class CredentialStore {
  /// The stored credentials of [feedUrl]; null when there are none (or the
  /// stored value is not a login). Throws [CredentialStoreUnavailable] when
  /// the keychain cannot be read, which is not the same as "no login".
  Future<FeedCredentials?> read(Uri feedUrl);

  Future<void> write(Uri feedUrl, FeedCredentials credentials);

  /// Removes the credentials of [feedUrl]; none stored is not an error.
  Future<void> delete(Uri feedUrl);
}

/// The keychain could not be read (locked, broken, unavailable). Callers must
/// not treat it as "no login": a request without the login would be refused
/// and would prompt the user for a password that is in fact still stored.
class CredentialStoreUnavailable implements Exception {
  const CredentialStoreUnavailable();

  @override
  String toString() => 'CredentialStoreUnavailable()';
}
