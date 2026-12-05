import '../../domain/sync.dart';
import '../../l10n/generated/app_localizations.dart';
import 'account_messages.dart';

/// "Synced 5 minutes ago", "Syncing…" or the failure line: the one-line state
/// of the sync, shared by the You account card and the account details.
///
/// The age of the last run is given to the minute, hour or day; a time ahead
/// of [now] reads as just now.
String syncStatusText(AppLocalizations l10n, SyncStatus status, DateTime now) {
  if (status.syncing) return l10n.accountSyncing;
  final until = status.retryAt;
  if (status.failure != null && until != null) {
    final wait = until.difference(now);
    if (wait > Duration.zero) {
      return l10n.accountSyncRateLimitedIn(accountWaitText(l10n, wait));
    }
  }
  if (status.failure == SyncFailureKind.network) {
    final block = status.block;
    if (block != null) {
      return block.isps.isEmpty
          ? l10n.accountSyncBlockedNoIsps
          : l10n.accountSyncBlocked(blockIspsText(block));
    }
  }
  if (status.failure case final failure?) {
    // "Will retry" only when the controller will.
    return SyncException(failure).retryable
        ? l10n.accountSyncFailed
        : l10n.accountSyncFailedNoRetry;
  }
  final last = status.lastSyncedAt;
  if (last == null) return l10n.accountSyncNever;
  final age = now.difference(last);
  if (age.inMinutes < 1) return l10n.accountSyncedJustNow;
  if (age.inHours < 1) return l10n.accountSyncedMinutesAgo(age.inMinutes);
  if (age.inDays < 1) return l10n.accountSyncedHoursAgo(age.inHours);
  return l10n.accountSyncedDaysAgo(age.inDays);
}
