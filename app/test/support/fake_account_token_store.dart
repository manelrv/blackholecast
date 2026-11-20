import 'package:blackholecast/domain/account_token_store.dart';

/// In-memory [AccountTokenStore]: no keychain.
class FakeAccountTokenStore implements AccountTokenStore {
  FakeAccountTokenStore([this.session]);

  StoredSession? session;
  bool failReads = false;
  bool failClears = false;
  bool failWrites = false;
  int writes = 0;
  int clears = 0;

  @override
  Future<StoredSession?> read() async {
    if (failReads) throw StateError('keychain locked');
    return session;
  }

  @override
  Future<void> write(StoredSession value) async {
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
}
