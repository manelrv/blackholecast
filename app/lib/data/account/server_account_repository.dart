import '../../domain/account_repository.dart';
import '../api/generated/exports.dart';
import 'account_api.dart';
import 'auth_session.dart';

/// The account against our server: [AccountApi] for the requests,
/// [AuthSession] for the tokens and the state.
class ServerAccountRepository implements AccountRepository {
  ServerAccountRepository({
    required this._api,
    required this._session,
    required String deviceName,
    this.logoutTimeout = const Duration(seconds: 3),
  }) : _deviceName = deviceName.length > _maxDeviceName
           ? deviceName.substring(0, _maxDeviceName)
           : deviceName;

  /// The server accepts at most 64 characters.
  static const _maxDeviceName = 64;

  /// How long sign-out waits for the server's logout, after the local
  /// tokens are already gone.
  final Duration logoutTimeout;

  final AccountApi _api;
  final AuthSession _session;
  final String _deviceName;

  /// A plain address: something, `@`, a domain with a dot, no spaces. The
  /// server is the real judge; this only saves a round trip on typos.
  static final _plainEmail = RegExp(r'^[^\s@]+@[^\s@.]+(\.[^\s@.]+)+$');

  /// Trimmed and lower-cased, like the server does.
  static String normalizeEmail(String email) => email.trim().toLowerCase();

  static String _validEmail(String email) {
    final normalized = normalizeEmail(email);
    if (!_plainEmail.hasMatch(normalized) || normalized.length > 254) {
      throw const AccountException(AccountFailureKind.invalidEmail);
    }
    return normalized;
  }

  @override
  Stream<AccountState> watch() => _session.watch();

  @override
  Future<void> requestCode(String email, String locale) =>
      _api.requestCode(CodeRequest(email: _validEmail(email), locale: locale));

  @override
  Future<void> signIn(
    String email,
    String code, {
    SignInCancellation? cancellation,
  }) async {
    final trimmed = code.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(trimmed)) {
      throw const AccountException(AccountFailureKind.invalidCode);
    }
    final response = await _api.token(
      TokenRequest(
        email: _validEmail(email),
        code: trimmed,
        deviceName: _deviceName,
      ),
    );
    final stored = await _session.signedIn(
      response,
      cancelled: () => cancellation?.isCancelled ?? false,
    );
    if (stored) return;
    // The user left the screen: the server already issued a session, so it is
    // revoked rather than left to expire (best effort).
    await _api
        .logout(response.accessToken, timeout: logoutTimeout)
        .then((_) {}, onError: (Object _) {});
    throw const AccountException(AccountFailureKind.cancelled);
  }

  @override
  Future<void> signOut() async {
    // Local first: the tokens are deleted and the state is SignedOut before
    // any request, so a slow or dead server cannot hold the user signed in.
    // Then the session is revoked on the server, best effort and with a short
    // deadline (it simply expires there when this fails). Also when no token
    // could be read (a locked keychain) the local tokens go.
    final token = await _session.currentAccessToken();
    // A keychain that cannot delete the tokens is reported, but only after
    // the server revoked the session: the user asked to sign out.
    AccountException? local;
    try {
      await _session.signOutLocally();
    } on AccountException catch (e) {
      local = e;
    }
    if (token != null) {
      await _api
          .logout(token, timeout: logoutTimeout)
          .then((_) {}, onError: (Object _) {});
    }
    if (local != null) throw local;
  }

  @override
  Future<DeleteAccountResult> deleteAccount() async {
    if (await _session.currentAccessToken() == null) {
      throw const AccountException(AccountFailureKind.notSignedIn);
    }
    // Everything below works for this session only: a session the user signs
    // in with meanwhile is never used, refreshed or cleared.
    final generation = _session.generation;
    final String first;
    try {
      first = await _session.accessToken(
        signOutOnRefusal: false,
        expectedGeneration: generation,
      );
    } on AccountException catch (e) {
      if (e.kind != AccountFailureKind.notSignedIn) rethrow;
      // The refresh token is refused: the session is dead.
      return _sessionDead(generation);
    }
    try {
      await _api.deleteAccount(first);
      return await _deleted(generation);
    } on AccountException catch (e) {
      if (e.kind != AccountFailureKind.notSignedIn) rethrow;
    }
    // The server refused the access token. Dead only if the refresh token is
    // refused too; otherwise the same call once more with the new token.
    final String second;
    try {
      second = await _session.accessToken(
        signOutOnRefusal: false,
        expectedGeneration: generation,
        forceRefresh: true,
      );
    } on AccountException catch (e) {
      if (e.kind != AccountFailureKind.notSignedIn) rethrow;
      return _sessionDead(generation);
    }
    try {
      await _api.deleteAccount(second);
    } on AccountException catch (e) {
      // A fresh token refused as well is not something to act on.
      if (e.kind == AccountFailureKind.notSignedIn) {
        throw const AccountException(AccountFailureKind.unknown);
      }
      rethrow;
    }
    return _deleted(generation);
  }

  /// `204`: the account is gone. This session is signed out; if the user
  /// signed in again meanwhile, that one stays.
  Future<DeleteAccountResult> _deleted(int generation) async {
    await _session.endSession(generation);
    return DeleteAccountResult.deleted;
  }

  Future<DeleteAccountResult> _sessionDead(int generation) async =>
      await _session.endSession(generation)
      ? DeleteAccountResult.sessionEnded
      : DeleteAccountResult.superseded;
}

/// The account of a build without a server (`BLACKHOLECAST_API_URL` empty):
/// always signed out; every operation fails with `accountsUnavailable`.
class UnavailableAccountRepository implements AccountRepository {
  const UnavailableAccountRepository();

  static const _failure = AccountException(
    AccountFailureKind.accountsUnavailable,
  );

  @override
  Stream<AccountState> watch() => Stream.value(const SignedOut());

  @override
  Future<void> requestCode(String email, String locale) =>
      Future.error(_failure);

  @override
  Future<void> signIn(
    String email,
    String code, {
    SignInCancellation? cancellation,
  }) => Future.error(_failure);

  @override
  Future<void> signOut() async {}

  @override
  Future<DeleteAccountResult> deleteAccount() => Future.error(_failure);
}
