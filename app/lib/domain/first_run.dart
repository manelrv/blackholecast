/// First run (`odd/tasks/first-run.md`, S1-S3): when the welcome shows and how
/// much of Home's "Start here" block there is.
///
/// Pure Dart: the stored flag lives behind `welcomeRepositoryProvider`.
library;

import 'account_repository.dart';

/// What the shell does about the welcome at start-up.
enum WelcomeDecision {
  /// A fresh install: show it.
  show,

  /// An existing user (subscriptions or a session): set the flag without
  /// showing anything, so an upgrade never shows it.
  markSeen,

  /// Already seen, or not known yet: do nothing (and ask again next launch).
  nothing,
}

/// The welcome shows once, on a first launch with no subscriptions and no
/// session. An unreadable keychain says nothing about the session, so it
/// neither shows the welcome nor sets the flag.
WelcomeDecision decideWelcome({
  required bool seen,
  required int subscriptions,
  required AccountState account,
}) {
  if (seen || account is AccountUnreadable) return WelcomeDecision.nothing;
  if (subscriptions > 0 || account is SignedIn) return WelcomeDecision.markSeen;
  return WelcomeDecision.show;
}

/// Subscriptions from which Home no longer suggests podcasts.
const homeStartHiddenFrom = 3;

/// How long a followed suggestion shows "Following" before its slot is
/// replaced, and how long the replacement fades in (and ignores taps).
const homeStartConfirm = Duration(milliseconds: 800);
const homeStartFade = Duration(milliseconds: 300);

/// How much of Home's "Start here" block shows.
enum HomeStart {
  /// No subscriptions: trending podcasts and the three ways to start.
  full,

  /// One or two subscriptions: a single "keep discovering" row.
  row,

  /// Three or more: gone (trending stays in Search).
  none,
}

HomeStart homeStartFor(int subscriptions) => subscriptions <= 0
    ? HomeStart.full
    : subscriptions < homeStartHiddenFrom
    ? HomeStart.row
    : HomeStart.none;

/// Where the "welcome seen" flag is kept (a device preference, never synced).
abstract interface class WelcomeRepository {
  Future<bool> isSeen();

  Future<void> markSeen();
}
