import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  test('account API refuses a cleartext base URL before any request', () async {
    var sends = 0;
    final h = Harness(
      MockClient((_) async {
        sends++;
        return http.Response('', 202);
      }),
      baseUrl: 'http://192.168.1.10:8080',
    );
    await expectLater(
      h.repository.requestCode('a@example.com', 'en'),
      throwsA(isA<AccountException>()),
    );
    expect(sends, 0);
  });

  test(
    'retry saves the received rotation after a transient keychain failure',
    () async {
      var rotations = 0;
      final h = Harness(
        MockClient((_) async {
          if (++rotations > 1) {
            return errorResponse(401, 'invalid_refresh_token');
          }
          return jsonResponse(
            200,
            tokenJson(access: 'access-2', refresh: 'refresh-2'),
          );
        }),
        session: storedSession(expires: epoch),
        baseUrl: 'https://example.com',
      );
      h.store.failWrites = true;
      expect(await failureOf(h.auth.accessToken), AccountFailureKind.unknown);
      expect(h.store.session?.refreshToken, 'refresh-1');
      expect(h.store.clears, 0);
      h.store.failWrites = false;
      expect(await h.auth.accessToken(), 'access-2');
      expect(h.store.session?.refreshToken, 'refresh-2');
      expect(rotations, 1);
    },
  );
}
