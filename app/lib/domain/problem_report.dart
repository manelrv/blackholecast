/// "Report a problem" (S2 of `odd/tasks/error-visibility.md`): the diagnostic
/// block of the email the user can send us.
///
/// Pure Dart. The block never holds the account email, tokens, device id, feed
/// URLs, titles, GUIDs or file paths (S4): only the values passed in below,
/// and the user reads and can edit it before sending.
library;

import 'sync.dart';

/// First line of the diagnostic block.
const diagnosticsHeader = '--- Diagnostics (you can edit or delete this) ---';

/// The plain-text diagnostic block, English keys so any report is readable.
/// [serverHost] is the host only (null: the build has no server).
String buildDiagnostics({
  required String appVersion,
  required int appBuild,
  required String platform,
  required String language,
  required String? serverHost,
  required bool signedIn,
  required SyncStatus sync,
  required DateTime now,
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
    'Server: ${serverHost == null || serverHost.isEmpty ? 'none' : serverHost}',
    'Signed in: ${signedIn ? 'yes' : 'no'}',
    'Last sync: $lastSync',
    'Block notice: $blockNotice',
    'Time: ${iso(now)}',
  ].join('\n');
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
