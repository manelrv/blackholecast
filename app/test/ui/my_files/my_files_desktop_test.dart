import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/my_files/my_files_table.dart';
import 'package:blackholecast/state/my_files.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/ax_tree_audit.dart';
import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';

/// The desktop My files (T6 of `odd/tasks/i42-local-audio.md`, artboard 04):
/// the list as a table at desktop widths, and the drop zone where the
/// platform takes dropped files.
final _files = [
  localFileOf(
    'a',
    title: 'Zulu',
    album: 'Beta',
    artist: 'Ana',
    duration: const Duration(minutes: 5),
    minute: 1,
  ),
  localFileOf(
    'b',
    title: 'Alpha',
    album: 'Beta',
    duration: const Duration(minutes: 30),
    minute: 2,
  ),
  localFileOf('c', title: 'Mike', minute: 3, artist: 'Ana'),
  localFileOf(
    'd',
    title: 'Delta',
    album: 'Alfa',
    duration: const Duration(minutes: 1),
    minute: 4,
  ),
];

Finder _file(String id) => find.byKey(ValueKey('my-file-$id'));
Finder _group(String key) => find.byKey(ValueKey('my-files-group-album-$key'));
final _table = find.byKey(const ValueKey('my-files-table'));
final _zone = find.byKey(const ValueKey('my-files-drop-zone'));

List<String> _shown(WidgetTester tester) {
  final rows = [
    for (final id in ['a', 'b', 'c', 'd'])
      if (_file(id).evaluate().isNotEmpty) id,
  ];
  rows.sort(
    (x, y) => tester
        .getTopLeft(_file(x))
        .dy
        .compareTo(tester.getTopLeft(_file(y)).dy),
  );
  return rows;
}

void main() {
  late FakeLocalFileLibrary library;
  late FakeEpisodeStateRepository states;
  late FakeEpisodePlayer player;
  late MemoryMyFilesViewStore store;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1300, 900),
    TargetPlatform platform = TargetPlatform.macOS,
    List<LocalFile>? files,
    MyFilesView view = const MyFilesView(),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    library = FakeLocalFileLibrary(files ?? _files);
    states = FakeEpisodeStateRepository();
    player = FakeEpisodePlayer();
    store = MemoryMyFilesViewStore(view);
    await pumpApp(
      tester,
      FakePodcastRepository(),
      episodeStates: states,
      localFiles: library,
      myFilesViewStore: store,
      player: player,
      overrides: [
        // Only the drop flag of the platform: the menu bar and the title bar
        // of a real macOS are not what these tests are about.
        platformServicesProvider.overrideWithValue(
          PlatformServices(
            nativeAudioEngine: false,
            androidEffects: false,
            backgroundRefresh: false,
            quickActions: false,
            appIntents: false,
            windowControls: false,
            homeWidget: false,
            desktopWindow: false,
            menuBar: false,
            unifiedTitleBar: false,
            onDeviceTranscription: false,
            fileDrop: platformServicesFor(platform).fileDrop,
          ),
        ),
      ],
    );
    await openMyFilesOver(tester);
  }

  group('table', () {
    testWidgets('a desktop width shows the table with its columns', (
      tester,
    ) async {
      await open(tester);
      expect(_table, findsOneWidget);
      for (final heading in [
        l10n.myFilesColumnTitle,
        l10n.myFilesColumnStatus,
        l10n.myFilesColumnDuration,
        l10n.myFilesColumnAdded,
      ]) {
        expect(
          find.descendant(
            of: _table,
            matching: find.text(heading.toUpperCase()),
          ),
          findsOneWidget,
          reason: heading,
        );
      }
    });

    testWidgets('a row has title with artist and album, duration, status and '
        'the date added', (tester) async {
      await open(tester);
      final row = _file('a');
      expect(
        find.descendant(of: row, matching: find.text('Zulu')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Ana · Beta')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('5:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text(
            DateFormat.yMMMd('en').format(_files.first.addedAt.toLocal()),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the status column says Unplayed, the time left or Played', (
      tester,
    ) async {
      await open(tester);
      await states.markPlayed(localFilesFeedUrl, 'a');
      await states.savePosition(
        localFilesFeedUrl,
        'b',
        const Duration(minutes: 20),
      );
      await tester.pumpAndSettle();
      Finder inRow(String id, String text) =>
          find.descendant(of: _file(id), matching: find.text(text));
      expect(inRow('a', l10n.myFilesRowPlayed), findsOneWidget);
      expect(inRow('b', l10n.episodeRemaining(10)), findsOneWidget);
      expect(inRow('c', l10n.myFilesStatusUnplayed), findsOneWidget);
    });

    testWidgets('the Added column gives way when the content is narrow', (
      tester,
    ) async {
      final date = DateFormat.yMMMd('en')
          .format(_files.first.addedAt.toLocal());
      Future<void> pumpRow(double width) => tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: MyFileTableRow(file: _files.first, state: null),
                ),
              ),
            ),
          ),
        ),
      );
      await pumpRow(640);
      expect(find.text('Zulu'), findsOneWidget);
      expect(find.text(date), findsNothing);
      await pumpRow(900);
      expect(find.text(date), findsOneWidget);
    });

    testWidgets('a phone width keeps the list', (tester) async {
      await open(tester, size: const Size(599, 1300));
      expect(_table, findsNothing);
      expect(_shown(tester), ['d', 'c', 'b', 'a']);
    });

    testWidgets('a tablet width keeps the list', (tester) async {
      await open(tester, size: const Size(700, 1000));
      expect(_table, findsNothing);
      expect(_shown(tester), ['d', 'c', 'b', 'a']);
    });

    testWidgets('the same rows in the same order as the list', (tester) async {
      await open(tester);
      expect(_shown(tester), ['d', 'c', 'b', 'a']);
    });

    testWidgets('sort applies to the table, and is the list\'s choice', (
      tester,
    ) async {
      await open(tester, view: const MyFilesView(sort: LocalFileSort.title));
      expect(_shown(tester), ['b', 'd', 'c', 'a']);
      await tester.tap(find.byKey(const ValueKey('my-files-sort')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(l10n.myFilesSortDuration).last,
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(store.view.sort, LocalFileSort.duration);
      expect(_shown(tester), ['b', 'a', 'd', 'c']);
    });

    testWidgets('groups start collapsed and open to the table rows', (
      tester,
    ) async {
      await open(
        tester,
        view: const MyFilesView(group: LocalFileGroupBy.album),
      );
      expect(_shown(tester), isEmpty);
      expect(_group('Alfa'), findsOneWidget);
      expect(_group('Beta'), findsOneWidget);
      await tester.tap(_group('Beta'));
      await tester.pumpAndSettle();
      expect(_shown(tester), ['b', 'a']);
      expect(store.view.isExpanded(LocalFileGroupBy.album, 'Beta'), isTrue);
    });

    testWidgets('tapping a row plays it; the menu is the list\'s', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(
        find.descendant(of: _file('a'), matching: find.text('Zulu')),
      );
      await tester.pump();
      expect(player.playCalls.single.$2.guid, 'a');

      await tester.tap(
        find.descendant(
          of: _file('b'),
          matching: find.byTooltip(l10n.myFilesOptions),
        ),
      );
      await tester.pumpAndSettle();
      for (final item in [
        l10n.episodeMenuPlayNext,
        l10n.episodeMenuAddLast,
        l10n.episodeMenuMarkPlayed,
        l10n.myFilesRename,
        l10n.myFilesDelete,
      ]) {
        expect(find.text(item), findsOneWidget, reason: item);
      }
      await tester.tap(find.text(l10n.myFilesDelete));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, l10n.myFilesDelete));
      await tester.pumpAndSettle();
      expect(library.deleted, ['b']);
      expect(_file('b'), findsNothing);
    });

    testWidgets('a played file and one in progress say so', (tester) async {
      await open(tester);
      await states.markPlayed(localFilesFeedUrl, 'a');
      await states.savePosition(
        localFilesFeedUrl,
        'b',
        const Duration(minutes: 15),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _file('a'),
          matching: find.text(l10n.myFilesRowPlayed),
        ),
        findsOneWidget,
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: _file('b'),
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      expect(bar.value, closeTo(0.5, 0.001));
    });

    testWidgets('the AX tree stays valid: table, groups, drop zone, menu', (
      tester,
    ) async {
      final watcher = AxTreeWatcher.start(tester);
      await open(tester);
      await tester.tap(
        find.descendant(
          of: _file('a'),
          matching: find.byTooltip(l10n.myFilesOptions),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      );
      await container
          .read(myFilesViewProvider.notifier)
          .setGroup(LocalFileGroupBy.album);
      await tester.pumpAndSettle();
      await tester.tap(_group('Beta'));
      await tester.pumpAndSettle();
      container.read(myFilesDropHoverProvider.notifier).set(true);
      await tester.pumpAndSettle();
      watcher.expectValid();
    });
  });

  group('drop zone', () {
    test('the three desktops take dropped files', () {
      for (final platform in TargetPlatform.values) {
        expect(
          platformServicesFor(platform).fileDrop,
          platform == TargetPlatform.macOS ||
              platform == TargetPlatform.windows ||
              platform == TargetPlatform.linux,
          reason: '$platform',
        );
      }
    });

    testWidgets('macOS shows it with the accepted formats', (tester) async {
      await open(tester);
      expect(_zone, findsOneWidget);
      expect(
        find.descendant(
          of: _zone,
          matching: find.text(l10n.myFilesDropZone(commonFormatsText())),
        ),
        findsOneWidget,
      );
    });

    testWidgets('it shows also when the list is empty, and at a narrow '
        'window', (tester) async {
      await open(tester, files: const [], size: const Size(599, 1300));
      expect(_zone, findsOneWidget);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('$platform has no drop zone and no drop line in the empty '
          'state', (tester) async {
        await open(tester, platform: platform, files: const []);
        expect(_zone, findsNothing);
        expect(find.text(l10n.myFilesWayDropTitle), findsNothing);
      });
    }

    for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
      testWidgets('$platform shows the drop zone', (tester) async {
        await open(tester, platform: platform);
        expect(_zone, findsOneWidget);
      });

      testWidgets('$platform lists the drop way in the empty state', (
        tester,
      ) async {
        await open(tester, platform: platform, files: const []);
        expect(find.text(l10n.myFilesWayDropTitle), findsOneWidget);
      });
    }

    testWidgets('the empty state lists the drop way on macOS', (tester) async {
      await open(tester, files: const []);
      expect(find.text(l10n.myFilesWayAddBody), findsOneWidget);
      expect(find.text(l10n.myFilesWayDropTitle), findsOneWidget);
      expect(find.text(l10n.myFilesWayDropBody), findsOneWidget);
    });

    testWidgets('files held over the window highlight the zone', (
      tester,
    ) async {
      await open(tester);
      expect(find.text(l10n.myFilesDropZoneOver), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      );
      container.read(myFilesDropHoverProvider.notifier).set(true);
      await tester.pump();
      expect(
        find.descendant(
          of: _zone,
          matching: find.text(l10n.myFilesDropZoneOver),
        ),
        findsOneWidget,
      );
      container.read(myFilesDropHoverProvider.notifier).set(false);
      await tester.pump();
      expect(find.text(l10n.myFilesDropZoneOver), findsNothing);
    });

    testWidgets('the Add audio button stays beside it', (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('my-files-add')), findsOneWidget);
    });
  });
}
