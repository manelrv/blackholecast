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

/// The keychain could not be read, so it is not known whether this device is
/// signed in. Nothing was deleted; reading again (a later call) may succeed.
class AccountUnreadable extends AccountState {
  const AccountUnreadable();

  @override
  bool operator ==(Object other) => other is AccountUnreadable;

  @override
  int get hashCode => (AccountUnreadable).hashCode;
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

  /// The server used up its daily budget of sign-in emails (`429`
  /// `login_mail_limit`): no code can be sent until the next UTC day.
  loginMailLimit,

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

  /// A sign-in, sign-out or refusal replaced the session while the call was
  /// getting its credentials: not a sign-out, the caller may try once more.
  sessionChanged,

  /// The operation was cancelled by the caller (the user left the screen).
  cancelled,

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

/// Lets a screen call off a sign-in that is in flight: when it is cancelled
/// before the answer is stored, nothing is saved.
class SignInCancellation {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}

/// How [AccountRepository.deleteAccount] ended (it throws when it cannot say).
enum DeleteAccountResult {
  /// The server confirmed (`204`); this device is signed out.
  deleted,

  /// The session was found dead (the server refuses its access token and its
  /// refresh token): this device is signed out, and whether the deletion went
  /// through cannot be known (if it did, the account no longer exists).
  sessionEnded,

  /// The user signed out and in again while the call was open: the new
  /// session was left alone, nothing more to tell.
  superseded,
}

/// The optional account (S16–S20). Every failure is an [AccountException].
abstract interface class AccountRepository {
  /// The current state, then every change.
  Stream<AccountState> watch();

  /// Emails a 6-digit sign-in code in [locale] (`en`, `es` or `ca`).
  Future<void> requestCode(String email, String locale);

  /// Signs in with the code from the email; creates the account on first use.
  /// With a [cancellation] that is cancelled before the answer is stored, no
  /// session is saved (the one the server issued is revoked, best effort) and
  /// this fails with [AccountFailureKind.cancelled].
  Future<void> signIn(
    String email,
    String code, {
    SignInCancellation? cancellation,
  });

  /// Signs out of this device: the local library is untouched.
  Future<void> signOut();

  /// Deletes the account and all its server data (S20). The local library is
  /// untouched. `204` signs out ([DeleteAccountResult.deleted]); a failure
  /// that leaves the outcome unknown (no connection, a 5xx) throws and keeps
  /// the session, to try again; a session found dead signs out
  /// ([DeleteAccountResult.sessionEnded]). Whatever ends the session clears
  /// only the session that started the call: one the user signed in with
  /// meanwhile is never touched.
  Future<DeleteAccountResult> deleteAccount();
}
