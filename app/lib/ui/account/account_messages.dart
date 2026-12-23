import '../../domain/account_repository.dart';
import '../../domain/block_status.dart';
import '../../l10n/generated/app_localizations.dart';

/// A wait as text: seconds up to two minutes, minutes (rounded up) after.
String accountWaitText(AppLocalizations l10n, Duration wait) {
  final seconds = wait.inSeconds < 1 ? 1 : wait.inSeconds;
  return seconds >= 120
      ? l10n.accountWaitMinutes((seconds / 60).ceil())
      : l10n.accountWaitSeconds(seconds);
}

/// The localized message of a failed account operation.
String accountErrorMessage(AppLocalizations l10n, AccountException error) =>
    switch (error.kind) {
      AccountFailureKind.invalidEmail => l10n.accountErrorInvalidEmail,
      AccountFailureKind.invalidCode => l10n.accountErrorInvalidCode,
      AccountFailureKind.codeExpired => l10n.accountErrorCodeExpired,
      AccountFailureKind.tooManyAttempts => l10n.accountErrorTooManyAttempts,
      AccountFailureKind.rateLimited =>
        error.retryAfter == null
            ? l10n.accountErrorRateLimited
            : l10n.accountErrorRateLimitedIn(
                accountWaitText(l10n, error.retryAfter!),
              ),
      AccountFailureKind.loginMailLimit => l10n.accountErrorLoginMailLimit,
      AccountFailureKind.mailUnavailable => l10n.accountErrorMailUnavailable,
      AccountFailureKind.accountsUnavailable =>
        l10n.accountErrorAccountsUnavailable,
      AccountFailureKind.mailFailed => l10n.accountErrorMailFailed,
      AccountFailureKind.network => l10n.accountErrorNetwork,
      AccountFailureKind.notSignedIn ||
      AccountFailureKind.sessionChanged ||
      AccountFailureKind.cancelled ||
      AccountFailureKind.invalidRequest ||
      AccountFailureKind.unknown => l10n.accountErrorUnknown,
    };

/// The language the sign-in email is written in: the app's, when the server
/// has it (`en`, `es`, `ca`).
String accountEmailLocale(String languageCode) =>
    const {'en', 'es', 'ca'}.contains(languageCode) ? languageCode : 'en';

/// The ISP names of a block as one line ("Movistar, DIGI"); empty with none.
String blockIspsText(BlockNotice block) => block.isps.join(', ');

/// The sign-in error while the server is blocked (LaLiga).
String accountBlockedMessage(AppLocalizations l10n, BlockNotice block) =>
    block.isps.isEmpty
    ? l10n.accountErrorBlockedNoIsps
    : l10n.accountErrorBlocked(blockIspsText(block));
