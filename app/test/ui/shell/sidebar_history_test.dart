import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/history/history_screen.dart';
import 'package:blackholecast/ui/my_files/my_files_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_history_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

/// I25: the desktop sidebar's Historial item, under My files.

final en = lookupAppLocalizations(const Locale('en'));

HistoryEntry entry(String guid, DateTime listenedAt) => HistoryEntry(
  feedUrl: Uri.parse('https://alpha.example.com/f'),
  guid: guid,
  listenedAt: listenedAt.toUtc(),
  episodeTitle: 'Episode $guid',
  podcastTitle: 'Alpha',
  enclosureUrl: Uri.parse('https://alpha.example.com/$guid.mp3'),
);

void main() {
  group('sidebar (desktop)', () {
    void wide(WidgetTester tester) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 900);
      addTearDown(tester.view.reset);
    }

    testWidgets('Historial sits under My files and opens the History', (
      tester,
    ) async {
      wide(tester);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        history: FakeHistoryRepository([entry('a1', DateTime(2026, 5, 10, 9))]),
        tab: ShellTab.home,
      );
      final myFiles = find.byKey(const ValueKey('sidebar-my-files'));
      final item = find.byKey(const ValueKey('sidebar-history'));
      expect(item, findsOneWidget);
      expect(
        find.descendant(of: item, matching: find.text(en.historyTitle)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: item, matching: find.byIcon(Icons.history)),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(item).dy,
        greaterThan(tester.getTopLeft(myFiles).dy),
      );
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(find.byType(HistoryScreen), findsOneWidget);
      expect(find.text('Episode a1'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-title')), findsOneWidget);
    });

    testWidgets('My files still opens from the sidebar', (tester) async {
      wide(tester);
      await pumpApp(tester, FakePodcastRepository(), tab: ShellTab.home);
      await tester.tap(find.byKey(const ValueKey('sidebar-my-files')));
      await tester.pumpAndSettle();
      expect(find.byType(MyFilesScreen), findsOneWidget);
    });
  });
}
