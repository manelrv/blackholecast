/// The tokens and account of a signed-in device.
class StoredSession {
  const StoredSession({
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    required this.userId,
    required this.email,
    this.origin = '',
  });

  final String accessToken;
  final DateTime accessExpiresAt;
  final String refreshToken;
  final String userId;
  final String email;

  /// The API this session was issued by (`AccountApi.origin`). The tokens are
  /// only ever sent there; empty for a session stored by a build that did not
  /// record it, which is never trusted.
  final String origin;

  StoredSession withOrigin(String origin) => StoredSession(
    accessToken: accessToken,
    accessExpiresAt: accessExpiresAt,
    refreshToken: refreshToken,
    userId: userId,
    email: email,
    origin: origin,
  );
}

/// Where the session lives between launches (the platform keychain).
abstract interface class AccountTokenStore {
  /// The stored session; null when there is none (or it is unreadable).
  /// Throws when the keychain itself fails.
  Future<StoredSession?> read();

  Future<void> write(StoredSession session);

  Future<void> clear();
}
