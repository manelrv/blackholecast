import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_folder_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';

final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
final humor = Folder(
  id: '11111111-1111-4111-8111-111111111111',
  name: 'Humor',
  colour: SmartListColour.sky,
  icon: FolderIcon.comedy,
  position: 0,
);

final entry = find.byKey(const ValueKey('my-files-entry'));

FakeLocalFileLibrary twoFiles() => FakeLocalFileLibrary([
  localFileOf('a', sizeBytes: 1000000),
  localFileOf('b', sizeBytes: 2500000, minute: 1),
]);

void wide(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
}

void main() {
  group('Library row (phone)', () {
    testWidgets('shows the file count and the space, and opens My files', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        localFiles: twoFiles(),
      );
      expect(
        find.descendant(of: entry, matching: find.text(l10n.myFilesTitle)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: entry,
          matching: find.text(l10n.myFilesCountSize(2, '3.5 MB')),
        ),
        findsOneWidget,
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(MyFilesScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('my-files-title')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    });

    testWidgets('is there without files and without subscriptions', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository());
      expect(
        find.descendant(of: entry, matching: find.text(l10n.myFilesEntryEmpty)),
        findsOneWidget,
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesEmptyTitle), findsOneWidget);
    });

    testWidgets('the Radio section has no My files row', (tester) async {
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        librarySectionStore: MemoryLibrarySectionStore('radio'),
      );
      expect(entry, findsNothing);
    });

    testWidgets('the subscriptions still open their podcast', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      await tester.tap(find.byKey(ValueKey(alpha.feedUrl)));
      await tester.pumpAndSettle();
      expect(find.byType(PodcastScreen), findsOneWidget);
    });
  });

  group('sidebar (desktop)', () {
    testWidgets(
      'My files sits under the folders with its count and opens in Library',
      (tester) async {
        wide(tester, 1000);
        await pumpApp(
          tester,
          FakePodcastRepository([alpha]),
          folders: FakeFolderRepository(
            folders: [humor],
            memberships: {alpha.feedUrl.toString(): humor.id},
          ),
          localFiles: twoFiles(),
          tab: ShellTab.home,
        );
        final item = find.byKey(const ValueKey('sidebar-my-files'));
        expect(item, findsOneWidget);
        expect(
          find.descendant(of: item, matching: find.text(l10n.myFilesTitle)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: item, matching: find.text('2')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(item).dy,
          greaterThan(
            tester
                .getTopLeft(find.byKey(ValueKey('sidebar-folder-${humor.id}')))
                .dy,
          ),
        );
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(find.byType(MyFilesScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
      },
    );

    testWidgets('a folder still opens its screen', (tester) async {
      wide(tester, 1000);
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        folders: FakeFolderRepository(
          folders: [humor],
          memberships: {alpha.feedUrl.toString(): humor.id},
        ),
        tab: ShellTab.home,
      );
      await tester.tap(find.byKey(ValueKey('sidebar-folder-${humor.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Humor'), findsWidgets);
      expect(find.byType(MyFilesScreen), findsNothing);
    });
  });
}
