import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the menu of [target] with a long press, then with a right-click, and
/// expects the episode actions each time (Play next only when [queueable]:
/// the episode that plays is not in the queue).
Future<void> expectEpisodeActions(
  WidgetTester tester,
  Finder target, {
  bool queueable = true,
}) async {
  final l10n = lookupAppLocalizations(const Locale('en'));
  for (final secondary in [false, true]) {
    if (secondary) {
      await tester.tap(target, buttons: kSecondaryButton);
    } else {
      await tester.longPress(target);
    }
    await tester.pumpAndSettle();
    for (final label in [
      l10n.episodeDownload,
      l10n.episodeMenuMarkPlayed,
      if (queueable) l10n.episodeMenuPlayNext,
    ]) {
      expect(find.text(label), findsOneWidget, reason: '$secondary $label');
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
  }
}
