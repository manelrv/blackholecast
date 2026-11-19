import 'package:blackholecast/data/credentials/secure_credential_store.dart';
import 'package:blackholecast/domain/credential_store.dart';
import 'package:blackholecast/domain/feed_credentials.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _credentials = FeedCredentials(username: 'u', password: 'p');

void main() {
  late SecureCredentialStore store;
  final feed = Uri.parse('https://a.example.com/feed?token=1');

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    store = SecureCredentialStore(const FlutterSecureStorage());
  });

  test('the default store never wipes an entry it cannot decrypt', () {
    final options = const SecureCredentialStore().storage.aOptions.toMap();
    expect(options['resetOnError'], 'false');
  });

  test('round-trips credentials under the normalized feed URL', () async {
    expect(await store.read(feed), isNull);
    await store.write(feed, _credentials);
    final read = await store.read(
      Uri.parse('HTTPS://A.example.com:443/feed?token=1#x'),
    );
    expect(read!.username, 'u');
    expect(read.password, 'p');
  });

  test('uses the documented key', () async {
    await store.write(feed, _credentials);
    final all = await const FlutterSecureStorage().readAll();
    expect(all.keys, ['feed_credentials:https://a.example.com/feed?token=1']);
    expect(all.values.single, '{"u":"u","p":"p"}');
  });

  test('delete removes them', () async {
    await store.write(feed, _credentials);
    await store.delete(feed);
    expect(await store.read(feed), isNull);
  });

  test('an unreadable value reads as null', () async {
    FlutterSecureStorage.setMockInitialValues({
      'feed_credentials:https://a.example.com/feed?token=1': 'not json',
    });
    expect(await store.read(feed), isNull);
    FlutterSecureStorage.setMockInitialValues({
      'feed_credentials:https://a.example.com/feed?token=1': '{"u":1}',
    });
    expect(await store.read(feed), isNull);
  });

  test('a platform exception on read is CredentialStoreUnavailable; write and delete throw', () async {
    final failing = SecureCredentialStore(_ThrowingStorage());
    await expectLater(
      failing.read(feed),
      throwsA(isA<CredentialStoreUnavailable>()),
    );
    await expectLater(
      failing.write(feed, _credentials),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(failing.delete(feed), throwsA(isA<PlatformException>()));
  });
}

class _ThrowingStorage extends FlutterSecureStorage {
  const _ThrowingStorage();

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'keychain');

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'keychain');

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: 'keychain');
}
