import 'package:intl/intl.dart';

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

/// The short reason of a failed run, with the HTTP status where it tells more
/// (a server error, a refused request, something unexpected).
String syncFailureReasonText(
  AppLocalizations l10n,
  SyncFailureKind kind,
  int? statusCode,
) {
  final reason = switch (kind) {
    SyncFailureKind.notSignedIn => l10n.accountSyncReasonNotSignedIn,
    SyncFailureKind.unauthorized => l10n.accountSyncReasonUnauthorized,
    SyncFailureKind.invalidCursor => l10n.accountSyncReasonInvalidCursor,
    SyncFailureKind.invalidRequest => l10n.accountSyncReasonInvalidRequest,
    SyncFailureKind.unavailable => l10n.accountSyncReasonUnavailable,
    SyncFailureKind.network => l10n.accountSyncReasonNetwork,
    SyncFailureKind.server => l10n.accountSyncReasonServer,
    SyncFailureKind.rateLimited => l10n.accountSyncReasonRateLimited,
    SyncFailureKind.sessionChanged => l10n.accountSyncReasonSessionChanged,
    SyncFailureKind.quotaExceeded => l10n.accountSyncReasonQuotaExceeded,
    SyncFailureKind.payloadTooLarge => l10n.accountSyncReasonPayloadTooLarge,
    SyncFailureKind.notFound => l10n.accountSyncReasonNotFound,
    SyncFailureKind.unknown => l10n.accountSyncReasonUnknown,
  };
  final showStatus = switch (kind) {
    SyncFailureKind.server ||
    SyncFailureKind.invalidRequest ||
    SyncFailureKind.unknown => statusCode != null,
    _ => false,
  };
  return showStatus
      ? l10n.accountSyncReasonStatus(reason, statusCode!)
      : reason;
}

/// The reason and the time of the last attempt, for the account details while
/// the sync is in a failed state; null when there is nothing to add: no
/// failure, a run in progress, or the LaLiga block notice (which explains the
/// failure itself and keeps priority).
({String reason, String attempt})? syncFailureDetails(
  AppLocalizations l10n,
  SyncStatus status,
  DateTime now,
  String locale,
) {
  final failure = status.failure;
  if (failure == null || status.syncing) return null;
  if (failure == SyncFailureKind.network && status.block != null) return null;
  final at = status.failedAt?.toLocal();
  final today = now.toLocal();
  final time = at == null
      ? null
      : at.year == today.year && at.month == today.month && at.day == today.day
      ? DateFormat.jm(locale).format(at)
      : '${DateFormat.MMMd(locale).format(at)}, ${DateFormat.jm(locale).format(at)}';
  return (
    reason: syncFailureReasonText(l10n, failure, status.failureStatusCode),
    attempt: time == null ? '' : l10n.accountSyncLastAttempt(time),
  );
}
