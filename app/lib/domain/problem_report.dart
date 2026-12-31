/// "Report a problem" (S2 of `odd/tasks/error-visibility.md`): the diagnostic
/// block of the email the user can send us.
///
/// Pure Dart. The block never holds the account email, tokens, device id, feed
/// URLs, titles, GUIDs, file paths or error messages (S4, S15): only the
/// values passed in below (the recent errors are a type name and a short code
/// each), and the user reads and can edit it before sending.
library;

import 'recent_errors.dart';
import 'sync.dart';

/// First line of the diagnostic block.
const diagnosticsHeader = '--- Diagnostics (you can edit or delete this) ---';

/// The plain-text diagnostic block, English keys so any report is readable.
/// [systemLanguage] is the device's first preferred language tag (`none` when
/// the platform reports none). [serverHost] is the host only (null: the build has no server).
String buildDiagnostics({
  required String appVersion,
  required int appBuild,
  required String platform,
  required String language,
  required String systemLanguage,
  required String? serverHost,
  required bool signedIn,
  required SyncStatus sync,
  required DateTime now,
  required List<RecentError> recentErrors,
}) {
  String iso(DateTime time) => time.toUtc().toIso8601String();
  final failure = sync.failure;
  final String lastSync;
  if (failure != null) {
    final status = sync.failureStatusCode;
    final at = sync.failedAt;
    lastSync =
        'failed (${failure.name}${status == null ? '' : ', http $status'})'
        '${at == null ? '' : ' at ${iso(at)}'}';
  } else if (sync.lastSyncedAt case final last?) {
    lastSync = 'ok at ${iso(last)}';
  } else {
    lastSync = 'never';
  }
  final block = sync.block;
  final blockNotice = block == null
      ? 'none'
      : block.isps.isEmpty
      ? 'LaLiga'
      : 'LaLiga (ISPs: ${block.isps.join(', ')})';
  return [
    diagnosticsHeader,
    'App: $appVersion ($appBuild)',
    'Platform: $platform',
    'Language: $language',
    'System language: $systemLanguage',
    'Server: ${serverHost == null || serverHost.isEmpty ? 'none' : serverHost}',
    'Signed in: ${signedIn ? 'yes' : 'no'}',
    'Last sync: $lastSync',
    'Block notice: $blockNotice',
    'Time: ${iso(now)}',
    ..._recentErrorLines(recentErrors),
  ].join('\n');
}

/// The "Recent errors" lines (S15), newest first, times in UTC; [errors] are
/// listed as given, so they are expected newest first.
List<String> _recentErrorLines(List<RecentError> errors) {
  const header = 'Recent errors (last 7 days, UTC):';
  if (errors.isEmpty) return ['$header none'];
  String two(int n) => n.toString().padLeft(2, '0');
  return [
    header,
    for (final e in errors)
      () {
        final t = e.time.toUtc();
        final code = e.code;
        return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-'
            '${two(t.day)} ${two(t.hour)}:${two(t.minute)} '
            '${e.source.name} ${e.kind}${code == null ? '' : ' $code'}';
      }(),
  ];
}

/// The `mailto:` link: [prompt], blank space for the user's text, then
/// [diagnostics]. Subject and body are percent-encoded.
String problemReportMailto({
  required String address,
  required String subject,
  required String prompt,
  required String diagnostics,
}) {
  final body = '$prompt\n\n\n\n$diagnostics';
  return 'mailto:$address?subject=${Uri.encodeComponent(subject)}'
      '&body=${Uri.encodeComponent(body)}';
}
