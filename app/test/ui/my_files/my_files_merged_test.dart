import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:blackholecast/ui/my_files/my_file_actions.dart'
    show MyFileAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_local_files.dart';
import 'my_files_helpers.dart';

/// T6 (table, shared menu), T9 (soon section) and T11 (iVoox lookup) together
/// on a desktop width.
void main() {
  final now = DateTime.utc(2026, 12, 19, 12);

  testWidgets('the soon section sits above the table, keys stay unique and '
      'the shared menu holds the iVoox lookup', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1300, 900);
    addTearDown(tester.view.reset);
    final file = LocalFile(
      id: 'a',
      title: 'doctordoom-ivoox185319262',
      path: '/files/a.mp3',
      originalName: 'doctordoom-ivoox185319262.mp3',
      sizeBytes: 1000,
      mimeType: 'audio/mpeg',
      titleFinal: false,
      addedAt: now.subtract(const Duration(days: 26)),
    );
    await openMyFiles(
      tester,
      library: FakeLocalFileLibrary([file]),
      autoDelete: MemoryAutoDeleteStore(
        settings: const AutoDeleteSettings(
          unplayed: UnplayedFilesRule.afterThirtyDays,
        ),
      ),
      clock: () => now,
    );
    final soon = find.byKey(const ValueKey('my-files-soon'));
    final table = find.byKey(const ValueKey('my-files-table'));
    expect(soon, findsOneWidget);
    expect(table, findsOneWidget);
    expect(tester.getTopLeft(soon).dy, lessThan(tester.getTopLeft(table).dy));
    expect(find.byKey(const ValueKey('my-file-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-soon-file-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-files-keep-a')), findsOneWidget);
    // The table row's menu.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('my-file-a')),
        matching: find.byType(PopupMenuButton<MyFileAction>),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.myFilesLookUpIvoox), findsOneWidget);
  });
}
