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
  }) : _deviceName = deviceName.length > _maxDeviceName
           ? deviceName.substring(0, _maxDeviceName)
           : deviceName;

  /// The server accepts at most 64 characters.
  static const _maxDeviceName = 64;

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
  Future<void> signIn(String email, String code) async {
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
    await _session.signedIn(response);
  }

  @override
  Future<void> signOut() async {
    // Best effort: the session is revoked on the server when this works, and
    // simply expires there when it does not. The local tokens go either way,
    // also when no token could be read (a locked keychain).
    final token = await _session.currentAccessToken();
    if (token != null) {
      await _api.logout(token).then((_) {}, onError: (Object _) {});
    }
    await _session.signOutLocally();
  }

  @override
  Future<void> deleteAccount() async {
    // A refused refresh token reports notSignedIn but keeps the tokens: they
    // go only once the server confirmed the deletion.
    final token = await _session.accessToken(signOutOnRefusal: false);
    await _api.deleteAccount(token);
    await _session.signOutLocally();
  }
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
  Future<void> signIn(String email, String code) => Future.error(_failure);

  @override
  Future<void> signOut() async {}

  @override
  Future<void> deleteAccount() => Future.error(_failure);
}
