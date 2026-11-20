import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Tests run without --dart-define=BLACKHOLECAST_API_URL: a build without a
  // server.
  test('a build without a server has no accounts', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(accountsAvailableProvider), isFalse);
    expect(container.read(authSessionProvider), isNull);
    final repository = container.read(accountRepositoryProvider);
    expect(await repository.watch().first, const SignedOut());
    try {
      await repository.requestCode('a@b.co', 'en');
      fail('expected AccountException');
    } on AccountException catch (e) {
      expect(e.kind, AccountFailureKind.accountsUnavailable);
    }
    await repository.signOut(); // Nothing to do, and no failure.
  });
}
