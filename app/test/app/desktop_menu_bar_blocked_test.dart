import 'package:blackholecast/state/update_required.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'desktop_menu_bar_test.dart' show open;

void main() {
  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(
        tester.element(find.byType(AppShell, skipOffstage: false)),
      );

  testWidgets('while the update screen blocks the app, no menu item acts', (
    tester,
  ) async {
    final (:menu, :player) = await open(tester, playing: false);
    expect(menu.item('Play/Pause').onSelected, isNotNull);
    containerOf(tester).read(updateRequiredProvider.notifier).require();
    await tester.pumpAndSettle();
    for (final label in [
      'Settings…',
      'Import OPML…',
      'Export OPML…',
      'Play/Pause',
      'Previous episode',
      'Player only mode',
      'Home',
      'Library',
      'Up Next',
      'Search',
      'Find',
      'You',
      'Action palette…',
    ]) {
      expect(menu.item(label).onSelected, isNull, reason: label);
    }
    expect(player.resumeCalls, 0);
  });

  testWidgets('the menu works again when the block lifts', (tester) async {
    final (:menu, :player) = await open(tester, playing: false);
    final container = containerOf(tester);
    container.read(updateRequiredProvider.notifier).require();
    await tester.pumpAndSettle();
    container.read(updateRequiredProvider.notifier).clear();
    await tester.pumpAndSettle();
    expect(menu.item('Play/Pause').onSelected, isNotNull);
    expect(menu.item('Home').onSelected, isNotNull);
  });
}
