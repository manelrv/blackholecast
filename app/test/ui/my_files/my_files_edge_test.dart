import 'package:blackholecast/domain/my_files_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_local_files.dart';
import '../../support/local_file_samples.dart';
import '../../support/fake_episode_player.dart';
import 'my_files_helpers.dart';
import 'my_files_menu_test.dart' show openMenu;

void main() {
  testWidgets('blank rename restores the tag title from the UI', (
    tester,
  ) async {
    final library = FakeLocalFileLibrary([
      localFileOf('a', title: 'Tag title'),
    ]);
    await library.rename('a', 'Override');
    await openMyFiles(tester, library: library);
    await openMenu(tester, 'a');
    await tester.tap(find.text(l10n.myFilesRename));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('my-files-rename')), '  ');
    await tester.pump();
    await tester.tap(find.text(l10n.myFilesSave));
    await tester.pumpAndSettle();
    expect((await library.get('a'))!.displayTitle, 'Tag title');
  });

  testWidgets('a group recreated after the last deletion starts collapsed', (
    tester,
  ) async {
    final library = FakeLocalFileLibrary([localFileOf('a', album: 'Edge')]);
    final store = MemoryMyFilesViewStore(
      const MyFilesView(
        group: LocalFileGroupBy.album,
        expanded: {
          LocalFileGroupBy.album: {'Edge'},
        },
      ),
    );
    await openMyFiles(tester, library: library, viewStore: store);
    expect(find.byKey(const ValueKey('my-file-a')), findsOneWidget);
    await library.delete('a');
    await tester.pumpAndSettle();
    expect(find.text(l10n.myFilesEmptyTitle), findsOneWidget);
    library.add(localFileOf('b', album: 'Edge'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('my-files-group-album-Edge')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('my-file-b')), findsNothing);
  });

  testWidgets('open groups of another mode are forgotten too', (tester) async {
    final library = FakeLocalFileLibrary([localFileOf('a', album: 'Edge')]);
    final store = MemoryMyFilesViewStore(
      const MyFilesView(
        expanded: {
          LocalFileGroupBy.album: {'Edge', 'Gone'},
        },
      ),
    );
    await openMyFiles(tester, library: library, viewStore: store);
    expect(store.view.expanded[LocalFileGroupBy.album], {'Edge'});
  });

  testWidgets('deleting the file that is playing unloads it first', (
    tester,
  ) async {
    final player = FakeEpisodePlayer();
    final library = FakeLocalFileLibrary([localFileOf('a', title: 'Tune')]);
    await openMyFiles(tester, library: library, player: player);
    await tester.tap(find.byKey(const ValueKey('my-file-a')));
    await tester.pump();
    await openMenu(tester, 'a');
    await tester.tap(find.text(l10n.myFilesDelete));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, l10n.myFilesDelete));
    await tester.pumpAndSettle();
    expect(player.unloadCalls, 1);
    expect(player.state.episode, isNull);
    expect(library.deleted, ['a']);
  });
}
