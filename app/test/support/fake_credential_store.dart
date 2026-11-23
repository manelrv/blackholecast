import 'package:blackholecast/domain/credential_store.dart';
import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [CredentialStore]: no keychain. [failWrites] and [failDeletes]
/// make the matching operation throw, like a locked keychain.
class FakeCredentialStore implements CredentialStore {
  final _byKey = <Uri, FeedCredentials>{};
  bool failWrites = false;
  bool failDeletes = false;
  bool failReads = false;

  /// Number of upcoming [write] calls that throw; [failWrites] fails all.
  int failNextWrites = 0;

  /// A write that fails leaves an unreadable entry that only a [delete] clears
  /// (an undecryptable value on Android): while true, writes throw until then.
  bool writesFailUntilDelete = false;

  /// When set, [write] / [delete] wait for it before changing anything.
  Future<void>? writeGate;
  Future<void>? deleteGate;

  /// Runs inside every [write], after it was recorded (e.g. to let another
  /// isolate change the subscription while the keychain is busy).
  Future<void> Function()? onWrite;
  final writes = <Uri>[];
  final deletes = <Uri>[];

  /// The stored credentials of [feedUrl], without going through the store API.
  FeedCredentials? peek(Uri feedUrl) => _byKey[normalizeFeedUrl(feedUrl)];

  void seed(Uri feedUrl, FeedCredentials credentials) =>
      _byKey[normalizeFeedUrl(feedUrl)] = credentials;

  @override
  Future<FeedCredentials?> read(Uri feedUrl) async {
    if (failReads) throw const CredentialStoreUnavailable();
    return _byKey[normalizeFeedUrl(feedUrl)];
  }

  @override
  Future<void> write(Uri feedUrl, FeedCredentials credentials) async {
    writes.add(normalizeFeedUrl(feedUrl));
    await writeGate;
    await onWrite?.call();
    if (failWrites || writesFailUntilDelete || failNextWrites > 0) {
      if (failNextWrites > 0) failNextWrites--;
      throw StateError('keychain locked');
    }
    _byKey[normalizeFeedUrl(feedUrl)] = credentials;
  }

  @override
  Future<void> delete(Uri feedUrl) async {
    deletes.add(normalizeFeedUrl(feedUrl));
    await deleteGate;
    if (failDeletes) throw StateError('keychain locked');
    writesFailUntilDelete = false;
    _byKey.remove(normalizeFeedUrl(feedUrl));
  }
}
