import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The queue is called "Up Next" / "Siguiente" / "Següent" everywhere (S4 of
/// `odd/tasks/desktop-windows-linux.md`), on every platform.
void main() {
  AppLocalizations of(String code) => lookupAppLocalizations(Locale(code));

  test('the queue has one name per language, in every place it is named', () {
    for (final (code, name) in [
      ('en', 'Up Next'),
      ('es', 'Siguiente'),
      ('ca', 'Següent'),
    ]) {
      final l10n = of(code);
      expect(l10n.queueTitle, name, reason: code);
      expect(l10n.shortcutUpNext, name, reason: code);
      expect(l10n.queueMenuRemove, contains(name), reason: code);
      expect(l10n.smartListReplaceQueueTitle, contains(name), reason: code);
      expect(l10n.folderPlayNewAdded(2), contains(name), reason: code);
    }
  });

  test('Spanish and Catalan no longer call the queue "A continuación"', () {
    for (final code in ['es', 'ca']) {
      final l10n = of(code);
      for (final text in [l10n.queueTitle, l10n.shortcutUpNext]) {
        expect(text, isNot(startsWith('A continuaci')), reason: code);
      }
    }
  });
}
