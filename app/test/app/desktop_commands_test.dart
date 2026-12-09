import 'package:blackholecast/app/desktop_commands.dart';
import 'package:blackholecast/domain/library_view.dart' show foldForSearch;
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final es = lookupAppLocalizations(const Locale('es'));
  String label(DesktopCommand c) =>
      desktopCommandLabel(es, c, const PlaybackSettings());

  test('the shortcuts of S4, as chips', () {
    List<String> chips(DesktopCommand c) => shortcutChips(en, c.activator!);
    expect(chips(DesktopCommand.palette), ['Ctrl', 'K']);
    expect(chips(DesktopCommand.find), ['Ctrl', 'F']);
    expect(chips(DesktopCommand.home), ['Ctrl', '1']);
    expect(chips(DesktopCommand.you), ['Ctrl', '5']);
    expect(chips(DesktopCommand.settings), ['Ctrl', ',']);
    expect(chips(DesktopCommand.playerOnly), ['Ctrl', 'Shift', 'M']);
    expect(chips(DesktopCommand.playPause), ['Space']);
    expect(chips(DesktopCommand.skipBack), ['←']);
    expect(chips(DesktopCommand.next), ['Ctrl', '→']);
    expect(chips(DesktopCommand.restart), ['Ctrl', '←']);
    expect(chips(DesktopCommand.quit), ['Ctrl', 'Q']);
    expect(chips(DesktopCommand.fullScreen), ['F11']);
    expect(chips(DesktopCommand.menu), ['F10']);
    expect(chips(DesktopCommand.shortcuts), ['Ctrl', 'F1']);
    expect(shortcutChips(es, DesktopCommand.playerOnly.activator!), [
      'Ctrl',
      'Mayús',
      'M',
    ]);
    expect(shortcutChips(es, DesktopCommand.playPause.activator!), ['Espacio']);
  });

  test('on the Mac the shortcuts are the menu bar ones, as chips', () {
    List<String> chips(DesktopCommand c) =>
        shortcutChips(en, commandActivator(c, mac: true)!);
    expect(chips(DesktopCommand.find), ['⌘', 'F']);
    expect(chips(DesktopCommand.home), ['⌘', '1']);
    expect(chips(DesktopCommand.settings), ['⌘', ',']);
    expect(chips(DesktopCommand.playerOnly), ['⇧', '⌘', 'M']);
    expect(chips(DesktopCommand.next), ['⌘', '→']);
    expect(chips(DesktopCommand.restart), ['⌘', '←']);
    expect(chips(DesktopCommand.palette), ['⌘', 'K']);
    expect(chips(DesktopCommand.playPause), ['Space']);
    expect(chips(DesktopCommand.skipBack), ['←']);
    expect(commandActivator(DesktopCommand.keepOnTop, mac: true), isNull);
    // Linux is untouched.
    expect(
      commandActivator(DesktopCommand.find, mac: false),
      DesktopCommand.find.activator,
    );
  });

  test('the Mac palette leaves out what the Mac does elsewhere', () {
    final mac = desktopPaletteCommandsFor(mac: true);
    expect(
      desktopPaletteCommands.where((c) => !mac.contains(c)),
      unorderedEquals([
        DesktopCommand.keepOnTop,
        DesktopCommand.fullScreen,
        DesktopCommand.shortcuts,
        DesktopCommand.about,
        DesktopCommand.quit,
      ]),
    );
    expect(desktopPaletteCommandsFor(mac: false), desktopPaletteCommands);
  });

  test('no two actions share a shortcut', () {
    final seen = <String>{};
    for (final c in DesktopCommand.values) {
      final a = c.activator;
      if (a == null) continue;
      expect(
        seen.add('${a.control}${a.shift}${a.trigger.keyId}'),
        isTrue,
        reason: '$c',
      );
    }
  });

  test('only the keys that edit text are guarded while typing', () {
    expect(
      DesktopCommand.values.where((c) => c.editing),
      unorderedEquals([
        DesktopCommand.playPause,
        DesktopCommand.skipBack,
        DesktopCommand.skipForward,
        DesktopCommand.restart,
        DesktopCommand.next,
      ]),
    );
  });

  test('every action of the palette and the sheet has a name', () {
    for (final c in DesktopCommand.values) {
      expect(label(c), isNotEmpty, reason: '$c');
    }
    for (final c in desktopSheetCommands.values.expand((c) => c)) {
      expect(c.activator, isNotNull, reason: '$c');
    }
    expect(label(DesktopCommand.upNext), 'Siguiente');
  });

  test('filter ignores case and accents and keeps the order', () {
    final all = desktopPaletteCommands;
    expect(filterCommands(all, '  ', label), all);
    expect(filterCommands(all, 'SIGUIENTE', label), [
      DesktopCommand.next,
      DesktopCommand.upNext,
    ]);
    // "Acerca de" and "Pantalla" are found without their accents or case.
    expect(filterCommands(all, 'reproduccion', label), isEmpty);
    expect(filterCommands(all, 'ajustes', label), [DesktopCommand.settings]);
    expect(filterCommands(all, 'zzz', label), isEmpty);
    expect(foldForSearch('Álbum Mayús Çñ'), 'album mayus cn');
  });
}
