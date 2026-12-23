import 'package:blackholecast/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'account_test_support.dart';

void main() {
  Future<AccountException> requestWith(
    String code, {
    Map<String, String> headers = const {},
  }) {
    final h = Harness(
      MockClient((_) async => errorResponse(429, code, headers: headers)),
    );
    return exceptionOf(() => h.repository.requestCode('a@b.co', 'en'));
  }

  test(
    '429 login_mail_limit is its own failure, not a generic rate limit',
    () async {
      final e = await requestWith(
        'login_mail_limit',
        headers: {'retry-after': '3600'},
      );
      expect(e.kind, AccountFailureKind.loginMailLimit);
    },
  );

  test('other 429 codes keep rateLimited and their Retry-After', () async {
    for (final code in ['rate_limited', 'something_new']) {
      final e = await requestWith(code, headers: {'retry-after': '42'});
      expect(e.kind, AccountFailureKind.rateLimited, reason: code);
      expect(e.retryAfter, const Duration(seconds: 42), reason: code);
    }
  });
}
