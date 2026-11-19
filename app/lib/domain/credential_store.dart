import 'feed_credentials.dart';

/// Where the username and password of private feeds are kept (the platform
/// keychain / keystore in production), keyed by the normalized feed URL
/// (`normalizeFeedUrl`).
abstract interface class CredentialStore {
  /// The stored credentials of [feedUrl]; null when there are none or they
  /// cannot be read.
  Future<FeedCredentials?> read(Uri feedUrl);

  Future<void> write(Uri feedUrl, FeedCredentials credentials);

  /// Removes the credentials of [feedUrl]; none stored is not an error.
  Future<void> delete(Uri feedUrl);
}
