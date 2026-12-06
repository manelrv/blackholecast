import 'package:blackholecast/domain/sync.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/account/sync_text.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The short reason shown in the account details for each failure kind (S3 of
/// sync-failure-diagnostics).
void main() {
  AppLocalizations l10nOf(String locale) =>
      lookupAppLocalizations(Locale(locale));

  final en = <(SyncFailureKind, int?), String>{
    (SyncFailureKind.notSignedIn, null): 'This device is not signed in',
    (SyncFailureKind.unauthorized, 401): 'The server signed this device out',
    (SyncFailureKind.invalidCursor, 400):
        'The server did not know where sync '
        'stopped',
    (SyncFailureKind.invalidRequest, 400):
        'The server refused the request (400)',
    (SyncFailureKind.invalidRequest, null): 'The server refused the request',
    (SyncFailureKind.unavailable, 503): 'This server does not offer accounts',
    (SyncFailureKind.network, null): 'Could not reach the server',
    (SyncFailureKind.server, 500): 'Server error (500)',
    (SyncFailureKind.server, null): 'Server error',
    (SyncFailureKind.rateLimited, 429): 'Server busy, retrying later',
    (SyncFailureKind.sessionChanged, null): 'The session changed, trying again',
    (SyncFailureKind.quotaExceeded, 413): 'Your server storage is full',
    (SyncFailureKind.payloadTooLarge, 413):
        'A transcript is too large to upload',
    (SyncFailureKind.notFound, 404): 'The server could not find an item',
    (SyncFailureKind.unknown, 418): 'Unexpected error (418)',
    (SyncFailureKind.unknown, null): 'Unexpected error',
  };

  test('every kind has a reason, with the status only where it helps', () {
    final t = l10nOf('en');
    en.forEach((key, text) {
      expect(syncFailureReasonText(t, key.$1, key.$2), text, reason: '$key');
    });
    for (final kind in SyncFailureKind.values) {
      expect(
        en.keys.any((k) => k.$1 == kind),
        isTrue,
        reason: '$kind is in the table',
      );
    }
  });

  test('es and ca have a text for every kind, without raw placeholders', () {
    for (final locale in ['es', 'ca']) {
      final t = l10nOf(locale);
      for (final kind in SyncFailureKind.values) {
        final text = syncFailureReasonText(t, kind, 500);
        expect(text, isNotEmpty, reason: '$locale $kind');
        expect(text, isNot(contains('{')), reason: '$locale $kind');
        expect(text, isNot(syncFailureReasonText(l10nOf('en'), kind, 500)));
      }
    }
  });

  test('the status line is the Account section wording', () {
    expect(
      syncFailureReasonText(l10nOf('es'), SyncFailureKind.network, null),
      'No se pudo conectar con el servidor',
    );
    expect(
      syncFailureReasonText(l10nOf('ca'), SyncFailureKind.network, null),
      "No s'ha pogut connectar amb el servidor",
    );
  });
}
