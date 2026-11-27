import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/ui/home/home_screen.dart';
import 'package:blackholecast/ui/lists/smart_list_editor_screen.dart';
import 'package:blackholecast/ui/lists/smart_list_screen.dart';
import 'package:blackholecast/ui/theme/bhc_colors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/pump_app.dart';
import 'lists_support.dart';

void main() {
  testWidgets('with no lists the section still offers New list', (
    tester,
  ) async {
    await openHomeWith(tester);

    expect(find.text('Lists'), findsOneWidget);
    expect(find.byKey(const ValueKey('smart-list-new')), findsOneWidget);
    expect(find.text('New list'), findsOneWidget);
    // The lists live on Home: Library no longer shows them.
    await openTab(tester, ShellTab.library);
    expect(find.text('Subscriptions · 2'), findsOneWidget);
    expect(find.text('Lists'), findsNothing);
    expect(find.byKey(const ValueKey('smart-list-new')), findsNothing);
  });

  testWidgets('New list opens the editor', (tester) async {
    await openHomeWith(tester);

    await tester.tap(find.byKey(const ValueKey('smart-list-new')));
    await tester.pumpAndSettle();

    expect(find.byType(SmartListEditorScreen), findsOneWidget);
  });

  testWidgets('a card shows name, marker, count and total time', (
    tester,
  ) async {
    await openHomeWith(
      tester,
      lists: [
        listOf(name: 'Morning'),
        listOf(
          id: '22222222-2222-4222-8222-222222222222',
          name: 'Played',
          colour: SmartListColour.rose,
          definition: const SmartListDefinition(
            states: [SmartListState.played],
          ),
        ),
      ],
    );

    final card = find.byKey(const ValueKey('smart-list-$listId'));
    expect(
      find.descendant(of: card, matching: find.text('Morning')),
      findsOneWidget,
    );
    // Alpha 30 min + 40 min + Bravo 20 min.
    expect(
      find.descendant(of: card, matching: find.text('3 episodes · 1 h 30 min')),
      findsOneWidget,
    );
    final marker = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('smart-list-marker-$listId')),
        matching: find.byType(Container),
      ),
    );
    final colours = BhcColors.of(tester.element(card));
    expect(
      (marker.decoration! as BoxDecoration).color,
      colours.listMarker(SmartListColour.sky),
    );
    expect(find.text('0 episodes'), findsOneWidget);
    // By name: Morning before Played.
    expect(
      tester.getTopLeft(find.text('Morning')).dx,
      lessThan(tester.getTopLeft(find.text('Played')).dx),
    );
  });

  testWidgets('a card opens the list screen', (tester) async {
    await openHomeWith(tester, lists: [listOf()]);

    await openListScreen(tester);

    expect(find.byType(SmartListScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
  });

  testWidgets('a new list appears as a card after Save', (tester) async {
    final setup = await openHomeWith(tester);
    await tester.tap(find.byKey(const ValueKey('smart-list-new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('smart-list-name')),
      'Fresh',
    );
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();

    expect(setup.lists.writes, ['create']);
    expect(find.byType(SmartListEditorScreen), findsNothing);
    expect(find.text('Fresh'), findsOneWidget);
  });
}
