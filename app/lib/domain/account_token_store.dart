/// The tokens and account of a signed-in device.
class StoredSession {
  const StoredSession({
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    required this.userId,
    required this.email,
  });

  final String accessToken;
  final DateTime accessExpiresAt;
  final String refreshToken;
  final String userId;
  final String email;
}

/// Where the session lives between launches (the platform keychain).
abstract interface class AccountTokenStore {
  /// The stored session; null when there is none (or it is unreadable).
  /// Throws when the keychain itself fails.
  Future<StoredSession?> read();

  Future<void> write(StoredSession session);

  Future<void> clear();
}
