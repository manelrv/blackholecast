import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/ui/lists/smart_list_editor_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_smart_list_repository.dart';
import 'lists_support.dart';

const _tall = Size(800, 3200);

Future<ListsSetup> _newEditor(
  WidgetTester tester, {
  List<SmartList> lists = const [],
}) async {
  final setup = await openLibraryWith(tester, lists: lists, size: _tall);
  await tester.tap(find.byKey(const ValueKey('smart-list-new')));
  await tester.pumpAndSettle();
  return setup;
}

Future<void> _name(WidgetTester tester, String name) async {
  await tester.enterText(find.byKey(const ValueKey('smart-list-name')), name);
  await tester.pump();
}

Future<SmartList> _save(WidgetTester tester, FakeSmartListRepository r) async {
  await tester.tap(find.widgetWithText(TextButton, 'Save'));
  await tester.pumpAndSettle();
  return r.current.single;
}

void main() {
  testWidgets('defaults: a new list saves with the default definition', (
    tester,
  ) async {
    final setup = await _newEditor(tester);
    await _name(tester, '  Quick  ');

    final saved = await _save(tester, setup.lists);

    expect(saved.name, 'Quick');
    expect(saved.colour, SmartListColour.mist);
    expect(saved.definition, const SmartListDefinition());
    expect(find.byType(SmartListEditorScreen), findsNothing);
  });

  testWidgets('colour swatches set the colour', (tester) async {
    final setup = await _newEditor(tester);
    await _name(tester, 'Rosy');

    await tester.tap(find.byKey(const ValueKey('colour-rose')));
    await tester.pump();

    expect((await _save(tester, setup.lists)).colour, SmartListColour.rose);
  });

  testWidgets('podcasts: All, or a chosen set found by search', (tester) async {
    final setup = await _newEditor(tester);
    await _name(tester, 'P');

    await tester.tap(find.byKey(const ValueKey('podcasts-pick')));
    await tester.pump();
    expect(find.text('0 podcasts chosen'), findsOneWidget);
    // Nothing chosen is not valid yet.
    expect(find.text('Choose at least one podcast.'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('podcasts-search')),
        matching: find.byType(TextField),
      ),
      'brav',
    );
    await tester.pump();
    expect(find.widgetWithText(CheckboxListTile, 'Alpha'), findsNothing);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bravo'));
    await tester.pump();
    expect(find.text('1 podcast chosen'), findsOneWidget);

    final saved = await _save(tester, setup.lists);
    expect(saved.definition.podcasts, ['https://example.com/bravo.xml']);
  });

  testWidgets(
    'state chips, switches, duration, published within, sort, limit',
    (tester) async {
      final setup = await _newEditor(tester);
      await _name(tester, 'Everything');

      await tester.tap(find.widgetWithText(FilterChip, 'Played'));
      await tester.tap(find.widgetWithText(FilterChip, 'Unplayed'));
      await tester.tap(find.byKey(const ValueKey('downloaded-only')));
      await tester.tap(find.byKey(const ValueKey('include-archived')));
      await tester.enterText(find.byKey(const ValueKey('min-minutes')), '10');
      await tester.enterText(find.byKey(const ValueKey('max-minutes')), '45');
      await tester.tap(find.byKey(const ValueKey('within-switch')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('within-days')), '14');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Longest'));
      await tester.tap(find.byKey(const ValueKey('limit-switch')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('limit-value')), '5');
      await tester.pump();

      final d = (await _save(tester, setup.lists)).definition;
      expect(d.states, [SmartListState.inProgress, SmartListState.played]);
      expect(d.downloadedOnly, isTrue);
      expect(d.includeArchived, isTrue);
      expect(d.minMinutes, 10);
      expect(d.maxMinutes, 45);
      expect(d.publishedWithinDays, 14);
      expect(d.sort, SmartListSort.longest);
      expect(d.limit, 5);
    },
  );

  testWidgets('title words are chips: added with Done, removed with delete', (
    tester,
  ) async {
    final setup = await _newEditor(tester);
    await _name(tester, 'Words');

    await tester.enterText(
      find.byKey(const ValueKey('include-words')),
      'Árbol',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.enterText(find.byKey(const ValueKey('include-words')), 'news');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.enterText(find.byKey(const ValueKey('exclude-words')), 'ads');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.widgetWithText(InputChip, 'news'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(InputChip, 'news'),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pump();

    final d = (await _save(tester, setup.lists)).definition;
    expect(d.includeWords, ['Árbol']);
    expect(d.excludeWords, ['ads']);
  });

  testWidgets('Auto-download and Notify are enabled switches, off by default, '
      'with no keep picker until auto-download is on', (tester) async {
    await _newEditor(tester);

    for (final key in ['auto-download', 'notify-new']) {
      final tile = tester.widget<SwitchListTile>(find.byKey(ValueKey(key)));
      expect(tile.onChanged, isNotNull, reason: key);
      expect(tile.value, isFalse, reason: key);
    }
    expect(find.text('Coming soon'), findsNothing);
    expect(find.byKey(const ValueKey('keep-slider')), findsNothing);
  });

  testWidgets('auto-download on shows the keep picker (1 to 100) and saves '
      'the chosen keep', (tester) async {
    final setup = await _newEditor(tester);
    await _name(tester, 'Auto');

    await tester.tap(find.byKey(const ValueKey('auto-download')));
    await tester.pump();
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('keep-slider')),
    );
    expect(slider.min, 1);
    expect(slider.max, 100);
    expect(find.text('Keep 5 episodes'), findsOneWidget);

    slider.onChanged!(30);
    await tester.pump();
    expect(find.text('Keep 30 episodes'), findsOneWidget);
    tester.widget<Slider>(find.byKey(const ValueKey('keep-slider'))).onChanged!(
      1,
    );
    await tester.pump();
    expect(find.text('Keep 1 episode'), findsOneWidget);
    tester.widget<Slider>(find.byKey(const ValueKey('keep-slider'))).onChanged!(
      30,
    );
    await tester.pump();

    final d = (await _save(tester, setup.lists)).definition;
    expect(d.autoDownload, isTrue);
    expect(d.keep, 30);
  });

  testWidgets('turning auto-download off again saves it off with no keep', (
    tester,
  ) async {
    final setup = await _newEditor(tester);
    await _name(tester, 'Auto');
    await tester.tap(find.byKey(const ValueKey('auto-download')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('auto-download')));
    await tester.pump();
    expect(find.byKey(const ValueKey('keep-slider')), findsNothing);

    final d = (await _save(tester, setup.lists)).definition;
    expect(d.autoDownload, isFalse);
    expect(d.keep, isNull);
  });

  testWidgets('Notify persists, and an existing list opens with its '
      'automation as stored', (tester) async {
    final setup = await openLibraryWith(
      tester,
      size: _tall,
      lists: [
        listOf(
          definition: const SmartListDefinition(
            autoDownload: true,
            keep: 12,
            notifyNew: true,
          ),
        ),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('smart-list-$listId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();

    expect(find.text('Keep 12 episodes'), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('notify-new')))
          .value,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('notify-new')));
    await tester.pump();

    final d = (await _save(tester, setup.lists)).definition;
    expect(d.autoDownload, isTrue);
    expect(d.keep, 12);
    expect(d.notifyNew, isFalse);
  });

  for (final (locale, keep) in [
    ('es', 'Conservar 5 episodios'),
    ('ca', 'Conserva 5 episodis'),
  ]) {
    testWidgets('the automation strings are translated ($locale)', (
      tester,
    ) async {
      await openLibraryWith(tester, locale: locale, size: _tall);
      await tester.tap(find.byKey(const ValueKey('smart-list-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto-download')));
      await tester.pump();
      expect(find.text(keep), findsOneWidget);
    });
  }

  testWidgets('the preview counts what the list would hold, live', (
    tester,
  ) async {
    await _newEditor(tester);
    expect(find.text('Matches 3 episodes'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('podcasts-pick')));
    await tester.pump();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bravo'));
    await tester.pump();
    expect(find.text('Matches 1 episode'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'Unplayed'));
    await tester.tap(find.widgetWithText(FilterChip, 'In progress'));
    await tester.tap(find.widgetWithText(FilterChip, 'Played'));
    await tester.pump();
    expect(find.text('Matches 0 episodes'), findsOneWidget);
  });

  testWidgets('an empty name is refused with a message and nothing is saved', (
    tester,
  ) async {
    final setup = await _newEditor(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();

    expect(
      find.text('Give the list a name of up to 80 characters.'),
      findsOneWidget,
    );
    expect(find.byType(SmartListEditorScreen), findsOneWidget);
    expect(setup.lists.writes, isEmpty);
  });

  testWidgets('no state, a bad range and a bad limit show their messages', (
    tester,
  ) async {
    final setup = await _newEditor(tester);
    await _name(tester, 'Bad');

    await tester.tap(find.widgetWithText(FilterChip, 'Unplayed'));
    await tester.tap(find.widgetWithText(FilterChip, 'In progress'));
    await tester.enterText(find.byKey(const ValueKey('min-minutes')), '50');
    await tester.enterText(find.byKey(const ValueKey('max-minutes')), '40');
    await tester.tap(find.byKey(const ValueKey('limit-switch')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('limit-value')), '900');
    await tester.pump();

    expect(find.text('Choose at least one state.'), findsOneWidget);
    expect(
      find.text(
        'Minutes must be from 0 to 1440, and the minimum cannot be above the maximum.',
      ),
      findsOneWidget,
    );
    expect(find.text('The limit must be from 1 to 500.'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(setup.lists.writes, isEmpty);
    expect(find.byType(SmartListEditorScreen), findsOneWidget);
  });

  testWidgets('a list too large to sync is refused with its own message', (
    tester,
  ) async {
    final urls = [
      for (var i = 0; i < 400; i++) 'https://example.com/${'x' * 190}/$i.xml',
    ];
    final setup = await openLibraryWith(
      tester,
      size: _tall,
      lists: [listOf(definition: SmartListDefinition(podcasts: urls))],
    );
    await openListScreen(tester);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This list is too large to sync. Remove some podcasts or words.',
      ),
      findsOneWidget,
    );
    await _name(tester, 'Renamed');
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(setup.lists.writes, isEmpty);
  });

  testWidgets('editing and saving updates the list', (tester) async {
    final setup = await openLibraryWith(
      tester,
      size: _tall,
      lists: [listOf(name: 'Morning')],
    );
    await openListScreen(tester);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();

    await _name(tester, 'Evening');
    await tester.tap(find.byKey(const ValueKey('colour-violet')));
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();

    expect(setup.lists.writes, ['update']);
    final saved = setup.lists.current.single;
    expect(saved.id, listId);
    expect(saved.name, 'Evening');
    expect(saved.colour, SmartListColour.violet);
    expect(find.byType(SmartListEditorScreen), findsNothing);
    expect(find.text('Evening'), findsOneWidget);
  });

  group('unsaved changes', () {
    testWidgets('Cancel with no change leaves at once', (tester) async {
      await _newEditor(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(SmartListEditorScreen), findsNothing);
      expect(find.text('Discard changes?'), findsNothing);
    });

    testWidgets(
      'Cancel after a change asks; Keep editing stays, Discard leaves',
      (tester) async {
        final setup = await _newEditor(tester);
        await _name(tester, 'Draft');

        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsOneWidget);

        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(find.byType(SmartListEditorScreen), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('smart-list-name')))
              .controller!
              .text,
          'Draft',
        );

        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
        expect(find.byType(SmartListEditorScreen), findsNothing);
        expect(setup.lists.writes, isEmpty);
      },
    );

    testWidgets('the system back gesture is guarded the same way', (
      tester,
    ) async {
      await _newEditor(tester);
      await _name(tester, 'Draft');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsOneWidget);
      expect(find.byType(SmartListEditorScreen), findsOneWidget);
    });
  });
}
