import 'package:blackholecast/domain/block_status.dart';
import 'package:blackholecast/domain/problem_report.dart';
import 'package:blackholecast/domain/recent_errors.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 6, 10, 30, 15);
  final at = DateTime.utc(2026, 12, 6, 9, 0, 0);

  String build({
    SyncStatus sync = const SyncStatus(),
    bool signedIn = true,
    String? serverHost = 'api.blackholecast.com',
    List<RecentError> recentErrors = const [],
  }) => buildDiagnostics(
    appVersion: '0.1.0',
    appBuild: 4,
    platform: 'iOS 26.1',
    language: 'es',
    systemLanguage: 'pl-PL',
    serverHost: serverHost,
    signedIn: signedIn,
    sync: sync,
    now: now,
    recentErrors: recentErrors,
  );

  String block(
    String lastSync, {
    String blockNotice = 'none',
    String server = 'api.blackholecast.com',
    String signed = 'yes',
  }) => [
    '--- Diagnostics (you can edit or delete this) ---',
    'App: 0.1.0 (4)',
    'Platform: iOS 26.1',
    'Language: es',
    'System language: pl-PL',
    'Server: $server',
    'Signed in: $signed',
    'Last sync: $lastSync',
    'Block notice: $blockNotice',
    'Time: 2026-12-06T10:30:15.000Z',
    'Recent errors (last 7 days, UTC): none',
  ].join('\n');

  final table = <String, (String, String)>{
    'never synced': (build(), block('never')),
    'ok': (
      build(sync: SyncStatus(lastSyncedAt: at)),
      block('ok at 2026-12-06T09:00:00.000Z'),
    ),
    'failed without status': (
      build(
        sync: SyncStatus(failure: SyncFailureKind.network, failedAt: at),
      ),
      block('failed (network) at 2026-12-06T09:00:00.000Z'),
    ),
    'failed with status': (
      build(
        sync: SyncStatus(
          failure: SyncFailureKind.server,
          failureStatusCode: 503,
          failedAt: at,
        ),
      ),
      block('failed (server, http 503) at 2026-12-06T09:00:00.000Z'),
    ),
    'failed without a time': (
      build(sync: const SyncStatus(failure: SyncFailureKind.unauthorized)),
      block('failed (unauthorized)'),
    ),
    'failed after an ok run reports the failure': (
      build(
        sync: SyncStatus(
          lastSyncedAt: DateTime.utc(2026, 12, 5),
          failure: SyncFailureKind.network,
          failedAt: at,
        ),
      ),
      block('failed (network) at 2026-12-06T09:00:00.000Z'),
    ),
    'block notice with ISPs': (
      build(
        sync: SyncStatus(
          failure: SyncFailureKind.network,
          failedAt: at,
          block: const BlockNotice(['Movistar', 'DIGI']),
        ),
      ),
      block(
        'failed (network) at 2026-12-06T09:00:00.000Z',
        blockNotice: 'LaLiga (ISPs: Movistar, DIGI)',
      ),
    ),
    'block notice without ISPs': (
      build(
        sync: SyncStatus(
          failure: SyncFailureKind.network,
          failedAt: at,
          block: const BlockNotice([]),
        ),
      ),
      block(
        'failed (network) at 2026-12-06T09:00:00.000Z',
        blockNotice: 'LaLiga',
      ),
    ),
    'signed out': (build(signedIn: false), block('never', signed: 'no')),
    'no server': (
      build(serverHost: null, signedIn: false),
      block('never', server: 'none', signed: 'no'),
    ),
  };

  for (final entry in table.entries) {
    test('diagnostics: ${entry.key}', () {
      expect(entry.value.$1, entry.value.$2);
    });
  }

  group('recent errors', () {
    test('are listed as given, one line each, in UTC (the S15 preview)', () {
      final text = build(
        recentErrors: [
          RecentError(
            time: DateTime.utc(2026, 12, 23, 10, 44, 59),
            source: ErrorSource.player,
            kind: 'PlayerException',
            code: '0',
          ),
          RecentError(
            time: DateTime.parse('2026-12-23T12:41:00+02:00'),
            source: ErrorSource.player,
            kind: 'AudioConnectionLost',
          ),
          RecentError(
            time: DateTime.utc(2026, 12, 2, 5, 3),
            source: ErrorSource.app,
            kind: 'FormatException',
          ),
        ],
      );
      expect(
        text.split('\n').skip(10).join('\n'),
        'Recent errors (last 7 days, UTC):\n'
        '2026-12-23 10:44 player PlayerException 0\n'
        '2026-12-23 10:41 player AudioConnectionLost\n'
        '2026-12-02 05:03 app FormatException',
      );
    });

    test('say none when there are no errors', () {
      expect(
        build().split('\n').last,
        'Recent errors (last 7 days, UTC): none',
      );
    });
  });

  test('a non-UTC time is written in UTC', () {
    final text = build(
      sync: SyncStatus(
        lastSyncedAt: DateTime.parse('2026-12-06T10:00:00+02:00'),
      ),
    );
    expect(text, contains('Last sync: ok at 2026-12-06T08:00:00.000Z'));
  });

  test('the block carries no personal data', () {
    final text = build(
      sync: SyncStatus(
        lastSyncedAt: at,
        failure: SyncFailureKind.server,
        failureStatusCode: 500,
        failedAt: at,
      ),
    );
    for (final secret in [
      '@',
      'ana',
      'token',
      'http://',
      'https://',
      'guid',
      '/Users/',
    ]) {
      expect(text.toLowerCase(), isNot(contains(secret)), reason: secret);
    }
  });

  test('mailto link encodes subject and body; the body starts with the '
      'description prompt', () {
    final link = problemReportMailto(
      address: 'hola@blackholecast.com',
      subject: 'BlackholeCast problem report',
      prompt: 'Describe what happened:',
      diagnostics: 'a b\nc&d=é',
    );
    expect(
      link,
      'mailto:hola@blackholecast.com'
      '?subject=BlackholeCast%20problem%20report'
      '&body=Describe%20what%20happened%3A%0A%0A%0A%0Aa%20b%0Ac%26d%3D%C3%A9',
    );
    final uri = Uri.parse(link);
    expect(uri.scheme, 'mailto');
    expect(
      uri.queryParameters['body'],
      'Describe what happened:\n\n\n\na b\nc&d=é',
    );
  });
}
