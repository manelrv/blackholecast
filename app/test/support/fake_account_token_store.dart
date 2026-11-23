import 'package:blackholecast/domain/account_token_store.dart';

/// In-memory [AccountTokenStore]: no keychain.
class FakeAccountTokenStore implements AccountTokenStore {
  FakeAccountTokenStore([this.session]);

  StoredSession? session;
  bool failReads = false;
  bool failClears = false;
  bool failWrites = false;
  int writes = 0;

  /// Runs at the start of every [write], before anything is stored (e.g. to
  /// cancel a sign-in while the keychain is busy).
  Future<void> Function()? onWrite;
  int clears = 0;

  /// The discarded refresh token, and whether writing it fails.
  String? discarded;
  bool failDiscarded = false;

  @override
  Future<StoredSession?> read() async {
    if (failReads) throw StateError('keychain locked');
    return session;
  }

  @override
  Future<void> write(StoredSession value) async {
    await onWrite?.call();
    if (failWrites) throw StateError('keychain locked');
    writes++;
    session = value;
  }

  @override
  Future<void> clear() async {
    if (failClears) throw StateError('keychain locked');
    clears++;
    session = null;
  }

  @override
  Future<String?> readDiscarded() async => discarded;

  @override
  Future<void> writeDiscarded(String? refreshToken) async {
    if (failDiscarded) throw StateError('keychain locked');
    discarded = refreshToken;
  }
}
