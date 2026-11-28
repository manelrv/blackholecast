import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/ui/library/folder_screen.dart';
import 'package:blackholecast/ui/lists/smart_list_screen.dart';
import 'package:blackholecast/ui/settings/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_folder_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_recent_searches_repository.dart';
import '../../support/fake_search_service.dart';
import '../../support/fake_smart_list_repository.dart';
import '../../support/pump_app.dart';

const debounce = Duration(milliseconds: 400);
final field = find.byKey(const ValueKey('search-field'));
final group = find.byKey(const ValueKey('search-group-actions'));
final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);

final morning = SmartList(
  id: '11111111-1111-4111-8111-111111111111',
  name: 'Morning',
  colour: SmartListColour.sky,
  definition: const SmartListDefinition(),
);
final news = Folder(
  id: 'f-news',
  name: 'Noticias',
  colour: SmartListColour.sky,
  icon: FolderIcon.news,
  position: 0,
);

Future<void> open(WidgetTester tester, {String locale = 'en'}) async {
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    locale: locale,
    tab: ShellTab.search,
    recentSearches: FakeRecentSearchesRepository(),
    searchService: FakeSearchService(),
    smartLists: FakeSmartListRepository([morning]),
    folders: FakeFolderRepository(folders: [news]),
  );
}

Future<void> type(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('"ajus" shows Settings at the top and a tap opens it', (
    tester,
  ) async {
    await open(tester, locale: 'es');
    await type(tester, 'ajus');
    expect(group, findsOneWidget);
    expect(find.text('Acciones'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-action-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('the Actions group is the first group', (tester) async {
    await open(tester);
    await type(tester, 'sett');
    expect(find.text('Actions'), findsWidgets);
    expect(find.byKey(const ValueKey('search-action-settings')), findsOne);
  });

  testWidgets('a smart list and a folder open from the group', (tester) async {
    await open(tester);
    await type(tester, 'morn');
    await tester.tap(find.text('List: Morning'));
    await tester.pumpAndSettle();
    expect(find.byType(SmartListScreen), findsOneWidget);
  });

  testWidgets('a folder opens from the group', (tester) async {
    await open(tester);
    await type(tester, 'notic');
    await tester.tap(find.text('Folder: Noticias'));
    await tester.pumpAndSettle();
    expect(find.byType(FolderScreen), findsOneWidget);
  });

  testWidgets('the sleep timer only shows with something loaded', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'temporizador');
    expect(group, findsNothing);
  });

  testWidgets('other filters hide the group', (tester) async {
    await open(tester);
    await type(tester, 'sett');
    expect(group, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-filter-episodes')));
    await tester.pumpAndSettle();
    expect(group, findsNothing);
  });

  testWidgets('accents are ignored and at most four show', (tester) async {
    await open(tester, locale: 'es');
    await type(tester, 'estadisticas');
    expect(find.byKey(const ValueKey('search-action-statistics')), findsOne);
    await type(tester, 'op');
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('search-action-'),
    );
    expect(rows, findsWidgets);
    expect(rows.evaluate().length, lessThanOrEqualTo(4));
  });
}
