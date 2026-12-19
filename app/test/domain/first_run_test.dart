import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/first_run.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decideWelcome', () {
    test('a fresh install (nothing seen, no subscriptions, signed out) '
        'shows it', () {
      expect(
        decideWelcome(
          seen: false,
          subscriptions: 0,
          account: const SignedOut(),
        ),
        WelcomeDecision.show,
      );
    });

    test('an existing user with subscriptions gets the flag set silently', () {
      expect(
        decideWelcome(
          seen: false,
          subscriptions: 3,
          account: const SignedOut(),
        ),
        WelcomeDecision.markSeen,
      );
    });

    test('a signed-in user gets the flag set silently', () {
      expect(
        decideWelcome(
          seen: false,
          subscriptions: 0,
          account: const SignedIn(email: 'a@b.co'),
        ),
        WelcomeDecision.markSeen,
      );
    });

    test('once seen it is never shown nor re-marked', () {
      expect(
        decideWelcome(seen: true, subscriptions: 0, account: const SignedOut()),
        WelcomeDecision.nothing,
      );
    });

    test(
      'an unreadable keychain decides nothing (asked again next launch)',
      () {
        expect(
          decideWelcome(
            seen: false,
            subscriptions: 0,
            account: const AccountUnreadable(),
          ),
          WelcomeDecision.nothing,
        );
      },
    );
  });

  group('homeStartFor', () {
    test('full with no subscriptions, one row with 1 or 2, none from 3', () {
      expect(homeStartFor(0), HomeStart.full);
      expect(homeStartFor(1), HomeStart.row);
      expect(homeStartFor(2), HomeStart.row);
      expect(homeStartFor(3), HomeStart.none);
      expect(homeStartFor(40), HomeStart.none);
      expect(homeStartHiddenFrom, 3);
    });
  });
}
