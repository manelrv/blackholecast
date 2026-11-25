import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_folder_repository.dart';
import '../../support/fake_smart_list_repository.dart';
import 'lists_support.dart';

const _tall = Size(800, 3200);
const _idNews = '33333333-3333-4333-8333-333333333333';
const _idFun = '44444444-4444-4444-8444-444444444444';
final _en = lookupAppLocalizations(const Locale('en'));

Folder _folder(String id, String name, int position) => Folder(
  id: id,
  name: name,
  colour: SmartListColour.sky,
  icon: FolderIcon.news,
  position: position,
);

Future<ListsSetup> _newEditor(
  WidgetTester tester, {
  List<Folder> folders = const [],
  Map<String, String?> members = const {},
  List<SmartList> lists = const [],
  String locale = 'en',
}) async {
  final setup = await openLibraryWith(
    tester,
    lists: lists,
    size: _tall,
    locale: locale,
    folders: FakeFolderRepository(folders: folders, memberships: members),
  );
  await tester.tap(
    lists.isEmpty
        ? find.byKey(const ValueKey('smart-list-new'))
        : find.byKey(ValueKey('smart-list-${lists.first.id}')),
  );
  await tester.pumpAndSettle();
  if (lists.isNotEmpty) {
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
  }
  return setup;
}

Future<SmartList> _save(WidgetTester tester, FakeSmartListRepository r) async {
  await tester.enterText(find.byKey(const ValueKey('smart-list-name')), 'F');
  await tester.tap(find.widgetWithText(TextButton, 'Save'));
  await tester.pumpAndSettle();
  return r.current.single;
}

void main() {
  final bravoKey = bravo.feedUrl.toString();

  testWidgets('the Folders filter lists the folders in order, with a '
      'count and the explanation', (tester) async {
    await _newEditor(
      tester,
      folders: [_folder(_idNews, 'News', 0), _folder(_idFun, 'Fun', 1)],
    );
    expect(find.text(_en.smartListFoldersLabel), findsOneWidget);
    expect(find.text(_en.smartListFoldersSelected(0)), findsOneWidget);
    expect(find.text(_en.smartListFoldersHint), findsOneWidget);
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('folder-option-$_idNews')))
          .dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('folder-option-$_idFun')))
            .dy,
      ),
    );
  });

  testWidgets('with no folders the section says so', (tester) async {
    await _newEditor(tester);
    expect(find.text(_en.smartListFoldersNone), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('choosing folders saves them; the preview follows', (
    tester,
  ) async {
    final setup = await _newEditor(
      tester,
      folders: [_folder(_idNews, 'News', 0), _folder(_idFun, 'Fun', 1)],
      members: {bravoKey: _idNews},
    );
    expect(find.text('Matches 3 episodes'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('folder-option-$_idNews')));
    await tester.pump();
    expect(find.text(_en.smartListFoldersSelected(1)), findsOneWidget);
    expect(find.text('Matches 1 episode'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('folder-option-$_idFun')));
    await tester.pump();
    expect(find.text(_en.smartListFoldersSelected(2)), findsOneWidget);

    final saved = await _save(tester, setup.lists);
    expect(saved.definition.folders, [_idNews, _idFun]);
    expect(saved.definition.podcasts, isNull);
    expect(saved.definition.toJson()['folders'], [_idNews, _idFun]);
  });

  testWidgets('folders and picked podcasts are a union', (tester) async {
    await _newEditor(
      tester,
      folders: [_folder(_idNews, 'News', 0)],
      members: {bravoKey: _idNews},
    );
    await tester.tap(find.byKey(const ValueKey('podcasts-pick')));
    await tester.pump();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Alpha'));
    await tester.pump();
    expect(find.text('Matches 2 episodes'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('folder-option-$_idNews')));
    await tester.pump();
    expect(find.text('Matches 3 episodes'), findsOneWidget);
  });

  testWidgets('no folder chosen saves a definition without the folders key', (
    tester,
  ) async {
    final setup = await _newEditor(
      tester,
      folders: [_folder(_idNews, 'News', 0)],
    );
    await tester.tap(find.byKey(const ValueKey('folder-option-$_idNews')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('folder-option-$_idNews')));
    await tester.pump();
    final saved = await _save(tester, setup.lists);
    expect(saved.definition.folders, isEmpty);
    expect(saved.definition.toJson().containsKey('folders'), isFalse);
  });

  testWidgets('editing a list keeps its folders, including one that is gone', (
    tester,
  ) async {
    const gone = '55555555-5555-4555-8555-555555555555';
    final setup = await _newEditor(
      tester,
      folders: [_folder(_idNews, 'News', 0), _folder(_idFun, 'Fun', 1)],
      lists: [
        listOf(definition: const SmartListDefinition(folders: [_idNews, gone])),
      ],
    );
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('folder-option-$_idNews')),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('folder-option-$_idFun')));
    await tester.pump();
    final saved = await _save(tester, setup.lists);
    expect(saved.definition.folders, [_idNews, gone, _idFun]);
  });

  testWidgets('50 folders is the most a list can name', (tester) async {
    final many = [
      for (var i = 0; i < 51; i++)
        _folder('00000000-0000-4000-8000-${'$i'.padLeft(12, '0')}', 'F$i', i),
    ];
    await _newEditor(tester, folders: many);
    Future<void> choose(Folder f) async {
      final finder = find.byKey(ValueKey('folder-option-${f.id}'));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    for (final f in many.take(50)) {
      await choose(f);
    }
    expect(find.text(_en.smartListFoldersSelected(50)), findsOneWidget);
    expect(find.text(_en.smartListIssueFolders), findsNothing);
    await choose(many.last);
    expect(find.text(_en.smartListFoldersSelected(51)), findsOneWidget);
    expect(find.text(_en.smartListIssueFolders), findsOneWidget);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('the folder filter is translated ($locale)', (tester) async {
      final l = lookupAppLocalizations(Locale(locale));
      await _newEditor(
        tester,
        folders: [_folder(_idNews, 'News', 0)],
        locale: locale,
      );
      expect(find.text(l.smartListFoldersLabel), findsOneWidget);
      expect(find.text(l.smartListFoldersSelected(0)), findsOneWidget);
      expect(l.smartListFoldersHint, isNot(_en.smartListFoldersHint));
    });
  }
}
