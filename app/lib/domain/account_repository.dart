/// Whether this device is signed in to an optional account (S16, S17).
sealed class AccountState {
  const AccountState();
}

/// No account on this device: the app works fully on its own (S16).
class SignedOut extends AccountState {
  const SignedOut();

  @override
  bool operator ==(Object other) => other is SignedOut;

  @override
  int get hashCode => (SignedOut).hashCode;
}

/// Signed in as [email].
class SignedIn extends AccountState {
  const SignedIn({required this.email});

  final String email;

  @override
  bool operator ==(Object other) => other is SignedIn && other.email == email;

  @override
  int get hashCode => Object.hash(SignedIn, email);
}

/// Why an account operation failed. The UI maps each kind to a localized
/// message.
enum AccountFailureKind {
  /// The email address is malformed.
  invalidEmail,

  /// The code is wrong, or no code is active.
  invalidCode,

  /// The server refused the request as malformed (the app sent something it
  /// should not have): a bug, shown as a generic error.
  invalidRequest,

  /// The code is older than its 10 minutes.
  codeExpired,

  /// The code was burned by too many wrong attempts; request a new one.
  tooManyAttempts,

  /// Too many requests; see [AccountException.retryAfter].
  rateLimited,

  /// The server has no mail provider configured.
  mailUnavailable,

  /// The server has no database configured: it does not offer accounts.
  accountsUnavailable,

  /// The mail provider failed; try again later.
  mailFailed,

  /// The device is not (or no longer) signed in.
  notSignedIn,

  /// No connection, a timeout or a connection error.
  network,

  /// Anything else (unexpected status, unreadable answer, keychain error).
  unknown,
}

/// A failed account operation. Never carries an email, code or token.
class AccountException implements Exception {
  const AccountException(this.kind, {this.retryAfter});

  final AccountFailureKind kind;

  /// For [AccountFailureKind.rateLimited]: how long to wait, when known.
  final Duration? retryAfter;

  @override
  String toString() => 'AccountException(${kind.name})';
}

/// The optional account (S16–S20). Every failure is an [AccountException].
abstract interface class AccountRepository {
  /// The current state, then every change.
  Stream<AccountState> watch();

  /// Emails a 6-digit sign-in code in [locale] (`en`, `es` or `ca`).
  Future<void> requestCode(String email, String locale);

  /// Signs in with the code from the email; creates the account on first use.
  Future<void> signIn(String email, String code);

  /// Signs out of this device: the local library is untouched.
  Future<void> signOut();

  /// Deletes the account and all its server data (S20), then signs out. The
  /// local library is untouched. Fails, staying signed in, when the server
  /// does not confirm.
  Future<void> deleteAccount();
}
