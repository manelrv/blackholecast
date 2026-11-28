import 'package:blackholecast/data/account/secure_account_token_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_test_support.dart';

void main() {
  late SecureAccountTokenStore store;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    store = SecureAccountTokenStore(const FlutterSecureStorage());
  });

  test('the default store uses the same keychain options as feed logins', () {
    final storage = const SecureAccountTokenStore().storage;
    expect(storage.aOptions.toMap()['resetOnError'], 'false');
    expect(storage.iOptions.toMap()['accessibility'], 'first_unlock');
  });

  test(
    'on macOS the file-based keychain is used (no team, no access group)',
    () {
      final options = const SecureAccountTokenStore().storage.mOptions.toMap();
      expect(options['usesDataProtectionKeychain'], 'false');
      expect(options['groupId'], isNull);
    },
  );

  test('round-trips a session under the account: prefix', () async {
    expect(await store.read(), isNull);
    await store.write(storedSession());
    final read = (await store.read())!;
    expect(read.accessToken, 'access-1');
    expect(read.refreshToken, 'refresh-1');
    expect(read.accessExpiresAt, epoch.add(const Duration(hours: 1)));
    expect(read.userId, 'u1');
    expect(read.email, 'ana@example.com');
    final all = await const FlutterSecureStorage().readAll();
    expect(all.keys, everyElement(startsWith('account:')));
    expect(all, isNotEmpty);
  });

  test('clear removes the session', () async {
    await store.write(storedSession());
    await store.clear();
    expect(await store.read(), isNull);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test('an unreadable value reads as no session', () async {
    await store.write(storedSession());
    final key = (await const FlutterSecureStorage().readAll()).keys.single;
    await const FlutterSecureStorage().write(key: key, value: 'not json');
    expect(await store.read(), isNull);
    await const FlutterSecureStorage().write(key: key, value: '{"a":1}');
    expect(await store.read(), isNull);
  });

  test('does not touch feed credentials', () async {
    await const FlutterSecureStorage().write(
      key: 'feed_credentials:https://a.example.com/f',
      value: '{"u":"u","p":"p"}',
    );
    await store.write(storedSession());
    await store.clear();
    expect(await const FlutterSecureStorage().readAll(), {
      'feed_credentials:https://a.example.com/f': '{"u":"u","p":"p"}',
    });
  });
}
