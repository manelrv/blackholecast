import 'dart:async';

import 'package:blackholecast/domain/bookmark.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/listening_history.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/widgets/empty_state.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lists/lists_support.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_folder_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final _en = lookupAppLocalizations(const Locale('en'));

/// The shared empty state that shows [title], with [icon].
void _expectEmpty(String title, IconData icon) {
  final state = find.ancestor(
    of: find.text(title),
    matching: find.byType(EmptyState),
  );
  expect(state, findsOneWidget, reason: title);
  expect(
    find.descendant(of: state, matching: find.byIcon(icon)),
    findsOneWidget,
    reason: title,
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.ensureVisible(find.byKey(ValueKey('tab-$name')));
  await tester.pump();
  await tester.tap(find.byKey(ValueKey('tab-$name')));
  await tester.pumpAndSettle();
}

void main() {
  group('empty collections use the shared empty state', () {
    testWidgets('Library without podcasts keeps Import OPML', (tester) async {
      await pumpApp(tester, FakePodcastRepository());
      _expectEmpty(_en.homeEmptyLibrary, Icons.library_music_outlined);
      expect(find.text(_en.homeEmptyLibraryHint), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, _en.opmlImportAction),
        findsOneWidget,
      );
    });

    testWidgets('a folder without podcasts', (tester) async {
      const id = '11111111-1111-4111-8111-111111111111';
      await pumpApp(
        tester,
        FakePodcastRepository(),
        folders: FakeFolderRepository(
          folders: const [
            Folder(
              id: id,
              name: 'News',
              colour: SmartListColour.sky,
              icon: FolderIcon.news,
              position: 0,
            ),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('folder-$id')));
      await tester.pumpAndSettle();
      _expectEmpty(_en.folderEmpty, Icons.folder_open_outlined);
    });

    testWidgets('Up Next', (tester) async {
      await pumpApp(tester, FakePodcastRepository(), tab: ShellTab.upNext);
      _expectEmpty(_en.queueEmpty, Icons.queue_music);
      expect(find.text(_en.queueEmptyHint), findsOneWidget);
    });

    testWidgets('History', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      await openHomeActivity(tester, 'history');
      _expectEmpty(_en.historyEmpty, Icons.history);
      expect(find.text(_en.historyEmptyHint), findsOneWidget);
    });

    testWidgets('Statistics', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      await openHomeActivity(tester, 'stats');
      _expectEmpty(_en.statsEmpty, Icons.bar_chart);
      expect(find.text(_en.statsEmptyHint), findsOneWidget);
    });

    testWidgets('Downloads', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      await openHomeActivity(tester, 'downloads');
      _expectEmpty(_en.downloadsEmpty, Icons.download_for_offline_outlined);
      expect(find.text(_en.downloadsEmptyHint), findsOneWidget);
    });

    testWidgets('Bookmarks', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      await openHomeActivity(tester, 'bookmarks');
      _expectEmpty(_en.bookmarksEmpty, Icons.bookmark_border);
      expect(find.byKey(const ValueKey('bookmarks-empty')), findsOneWidget);
    });

    testWidgets('a smart list without episodes', (tester) async {
      await openHomeWith(
        tester,
        lists: [
          listOf(definition: const SmartListDefinition(downloadedOnly: true)),
        ],
      );
      await openListScreen(tester);
      _expectEmpty(_en.smartListEmpty, Icons.filter_list_off);
    });

    testWidgets('every tab of a podcast and the archived view', (tester) async {
      final p = podcastOf('Alpha', episodes: [episodeOf('A1')]);
      final states = FakeEpisodeStateRepository()
        ..seed(p.feedUrl, 'A1', const EpisodeState(played: true));
      await pumpApp(tester, FakePodcastRepository([p]), episodeStates: states);
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      _expectEmpty(_en.podcastEmptyUnplayed, Icons.done_all);
      await _tab(tester, 'inProgress');
      _expectEmpty(_en.podcastEmptyInProgress, Icons.play_circle_outline);
      await _tab(tester, 'downloaded');
      _expectEmpty(
        _en.podcastEmptyDownloaded,
        Icons.download_for_offline_outlined,
      );
      await tester.tap(find.byTooltip(_en.podcastFilterMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_en.podcastShowArchived));
      await tester.pumpAndSettle();
      _expectEmpty(_en.podcastNoArchived, Icons.archive_outlined);
    });

    testWidgets('the All tab of a podcast without episodes', (tester) async {
      await pumpApp(tester, FakePodcastRepository([podcastOf('Alpha')]));
      await tester.tap(libraryPodcast('Alpha'));
      await tester.pumpAndSettle();
      await _tab(tester, 'all');
      _expectEmpty(_en.podcastEmptyAll, Icons.podcasts);
    });
  });

  group('collections show a spinner until the first value', () {
    Future<void> openPending(
      WidgetTester tester,
      String activity,
      List<Override> overrides,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([podcastOf('Alpha')]),
        overrides: overrides,
      );
      await openHomeActivity(tester, activity);
    }

    void expectLoading() {
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(EmptyState), findsNothing);
    }

    testWidgets('Downloads, then the empty state after an empty value', (
      tester,
    ) async {
      final controller = StreamController<List<EpisodeDownload>>();
      addTearDown(controller.close);
      await openPending(tester, 'downloads', [
        downloadsProvider.overrideWith((ref) => controller.stream),
      ]);
      expectLoading();
      controller.add(const []);
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectEmpty(_en.downloadsEmpty, Icons.download_for_offline_outlined);
    });

    testWidgets('History, then the empty state after an empty value', (
      tester,
    ) async {
      final controller = StreamController<List<HistoryEntry>>();
      addTearDown(controller.close);
      await openPending(tester, 'history', [
        historyProvider.overrideWith((ref) => controller.stream),
      ]);
      expectLoading();
      controller.add(const []);
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectEmpty(_en.historyEmpty, Icons.history);
    });

    testWidgets('Bookmarks, then the empty state after an empty value', (
      tester,
    ) async {
      final controller = StreamController<List<Bookmark>>();
      addTearDown(controller.close);
      await openPending(tester, 'bookmarks', [
        allBookmarksProvider.overrideWith((ref, q) => controller.stream),
      ]);
      expectLoading();
      controller.add(const []);
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectEmpty(_en.bookmarksEmpty, Icons.bookmark_border);
    });

    testWidgets('Statistics, then the empty state after an empty value', (
      tester,
    ) async {
      final controller = StreamController<ListeningStats>();
      addTearDown(controller.close);
      await openPending(tester, 'stats', [
        listeningStatsProvider.overrideWith((ref, key) => controller.stream),
      ]);
      expectLoading();
      controller.add(const ListeningStats());
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectEmpty(_en.statsEmpty, Icons.bar_chart);
    });

    testWidgets('Up Next, then the empty state after an empty value', (
      tester,
    ) async {
      final controller = StreamController<List<QueueEntry>>();
      addTearDown(controller.close);
      await pumpApp(
        tester,
        FakePodcastRepository(),
        overrides: [queueProvider.overrideWith((ref) => controller.stream)],
        tab: ShellTab.home,
      );
      await tester.tap(
        find.byType(NavigationDestination).at(ShellTab.upNext.index),
      );
      await _settle(tester);
      expectLoading();
      controller.add(const []);
      await _settle(tester);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectEmpty(_en.queueEmpty, Icons.queue_music);
    });
  });

  group('the empty folder text names the real gesture', () {
    testWidgets('en says long press, es and ca differ and name no menu', (
      tester,
    ) async {
      expect(_en.folderEmpty.toLowerCase(), contains('long press'));
      expect(_en.folderEmpty.toLowerCase(), isNot(contains('menu')));
      for (final code in ['es', 'ca']) {
        final t = lookupAppLocalizations(Locale(code));
        expect(t.folderEmpty, isNot(_en.folderEmpty));
        expect(t.folderEmpty.toLowerCase(), isNot(contains('menú')));
        expect(t.folderEmpty.toLowerCase(), isNot(contains('menu')));
      }
    });
  });
}
