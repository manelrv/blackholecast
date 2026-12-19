import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import '../../support/pump_app.dart';
import 'my_files_helpers.dart';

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

Finder file(String id) => find.byKey(ValueKey('my-file-$id'));
Finder groupHeader(LocalFileGroupBy mode, String key) =>
    find.byKey(ValueKey('my-files-group-${mode.name}-$key'));

/// The ids of the rows on screen, top to bottom.
List<String> shown(WidgetTester tester) {
  final rows = [
    for (final id in ['a', 'b', 'c', 'd', 'e'])
      if (file(id).evaluate().isNotEmpty) id,
  ];
  rows.sort(
    (x, y) =>
        tester.getTopLeft(file(x)).dy.compareTo(tester.getTopLeft(file(y)).dy),
  );
  return rows;
}

Future<void> choose(WidgetTester tester, String control, String option) async {
  await tester.tap(find.byKey(ValueKey(control)));
  await tester.pumpAndSettle();
  // The text is not a hit target of its own inside the menu item; the
  // assertions of each test check the effect of the choice.
  await tester.tap(find.text(option).last, warnIfMissed: false);
  await tester.pumpAndSettle();
}

void main() {
  late MemoryMyFilesViewStore store;
  late FakeLocalFileLibrary library;
  late FakeEpisodeStateRepository states;

  Future<void> open(
    WidgetTester tester, {
    MyFilesView view = const MyFilesView(),
  }) async {
    store = MemoryMyFilesViewStore(view);
    library = FakeLocalFileLibrary(_files);
    states = FakeEpisodeStateRepository();
    await pumpApp(
      tester,
      FakePodcastRepository(),
      episodeStates: states,
      localFiles: library,
      myFilesViewStore: store,
    );
    await openMyFilesOver(tester);
  }

  testWidgets('by default: recently added, no groups', (tester) async {
    await open(tester);
    expect(shown(tester), ['d', 'c', 'b', 'a']);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('my-files-sort')),
        matching: find.text(l10n.myFilesSortRecent),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('my-files-group')),
        matching: find.text(l10n.myFilesGroupNone),
      ),
      findsOneWidget,
    );
  });

  group('sort', () {
    testWidgets('title, duration (longest first) and in progress first', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'my-files-sort', l10n.myFilesSortTitle);
      expect(shown(tester), ['b', 'd', 'c', 'a']);
      expect(store.view.sort, LocalFileSort.title);
      await choose(tester, 'my-files-sort', l10n.myFilesSortDuration);
      expect(shown(tester), ['b', 'a', 'd', 'c']);
      await states.savePosition(
        localFilesFeedUrl,
        'a',
        const Duration(seconds: 9),
      );
      await tester.pumpAndSettle();
      await choose(tester, 'my-files-sort', l10n.myFilesSortInProgress);
      expect(shown(tester), ['a', 'd', 'c', 'b']);
    });
  });

  group('group', () {
    testWidgets('groups start collapsed, with counts; untagged last', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'my-files-group', l10n.myFilesGroupAlbum);
      expect(store.view.group, LocalFileGroupBy.album);
      expect(shown(tester), isEmpty);
      final headers = [
        for (final key in ['Alfa', 'Beta', ''])
          tester.getTopLeft(groupHeader(LocalFileGroupBy.album, key)).dy,
      ];
      expect(headers, [...headers]..sort());
      expect(
        find.descendant(
          of: groupHeader(LocalFileGroupBy.album, 'Beta'),
          matching: find.text('Beta'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: groupHeader(LocalFileGroupBy.album, 'Beta'),
          matching: find.text(l10n.myFilesFileCount(2)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: groupHeader(LocalFileGroupBy.album, ''),
          matching: find.text(l10n.myFilesNoAlbum),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the first time a grouping is chosen, every group is '
        'collapsed: tagged and untagged files, in all three modes', (
      tester,
    ) async {
      await open(tester);
      // One file in progress and one played, so Status has all three groups.
      await states.savePosition(
        localFilesFeedUrl,
        'a',
        const Duration(seconds: 9),
      );
      await states.markPlayed(localFilesFeedUrl, 'b');
      await tester.pumpAndSettle();
      for (final (control, mode, keys) in [
        (l10n.myFilesGroupAlbum, LocalFileGroupBy.album, ['Alfa', 'Beta', '']),
        (l10n.myFilesGroupArtist, LocalFileGroupBy.artist, ['Ana', '']),
        (
          l10n.myFilesGroupStatus,
          LocalFileGroupBy.status,
          ['inProgress', 'unplayed', 'played'],
        ),
      ]) {
        await choose(tester, 'my-files-group', control);
        expect(store.view.group, mode);
        expect(store.view.expanded[mode] ?? const <String>{}, isEmpty);
        expect(shown(tester), isEmpty, reason: '$mode shows no row');
        for (final key in keys) {
          expect(
            groupHeader(mode, key),
            findsOneWidget,
            reason: '$mode group "$key" is there, collapsed',
          );
        }
      }
    });

    testWidgets('a group opens and closes, the sort applies inside it', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'my-files-group', l10n.myFilesGroupAlbum);
      await tester.tap(groupHeader(LocalFileGroupBy.album, 'Beta'));
      await tester.pumpAndSettle();
      expect(shown(tester), ['b', 'a']);
      expect(store.view.expanded[LocalFileGroupBy.album], {'Beta'});
      await choose(tester, 'my-files-sort', l10n.myFilesSortTitle);
      expect(shown(tester), ['b', 'a']);
      await choose(tester, 'my-files-sort', l10n.myFilesSortDuration);
      expect(shown(tester), ['b', 'a']);
      await choose(tester, 'my-files-sort', l10n.myFilesSortRecent);
      expect(shown(tester), ['b', 'a']);
      await tester.tap(groupHeader(LocalFileGroupBy.album, 'Beta'));
      await tester.pumpAndSettle();
      expect(shown(tester), isEmpty);
      expect(store.view.expanded[LocalFileGroupBy.album], isEmpty);
    });

    testWidgets('artist: files without one go to No artist', (tester) async {
      await open(
        tester,
        view: const MyFilesView(group: LocalFileGroupBy.artist),
      );
      expect(
        find.descendant(
          of: groupHeader(LocalFileGroupBy.artist, ''),
          matching: find.text(l10n.myFilesNoArtist),
        ),
        findsOneWidget,
      );
      expect(groupHeader(LocalFileGroupBy.artist, 'Ana'), findsOneWidget);
    });

    testWidgets('status: In progress, Unplayed, Played', (tester) async {
      await open(
        tester,
        view: const MyFilesView(group: LocalFileGroupBy.status),
      );
      await states.savePosition(
        localFilesFeedUrl,
        'a',
        const Duration(seconds: 9),
      );
      await states.markPlayed(localFilesFeedUrl, 'b');
      await tester.pumpAndSettle();
      for (final (key, label) in [
        ('inProgress', l10n.myFilesStatusInProgress),
        ('unplayed', l10n.myFilesStatusUnplayed),
        ('played', l10n.myFilesStatusPlayed),
      ]) {
        expect(
          find.descendant(
            of: groupHeader(LocalFileGroupBy.status, key),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
    });

    testWidgets('each mode keeps its own open groups', (tester) async {
      await open(
        tester,
        view: const MyFilesView(
          group: LocalFileGroupBy.artist,
          expanded: {
            LocalFileGroupBy.album: {'Beta'},
          },
        ),
      );
      expect(shown(tester), isEmpty);
      await choose(tester, 'my-files-group', l10n.myFilesGroupAlbum);
      expect(shown(tester), ['b', 'a']);
    });
  });

  group('remembered', () {
    testWidgets('sort, group and open groups come back after a restart', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'my-files-sort', l10n.myFilesSortTitle);
      await choose(tester, 'my-files-group', l10n.myFilesGroupAlbum);
      await tester.tap(groupHeader(LocalFileGroupBy.album, 'Alfa'));
      await tester.pumpAndSettle();
      final saved = store.view;
      // A new app on the same stored choice.
      await tester.pumpWidget(const SizedBox());
      await open(tester, view: saved);
      expect(shown(tester), ['d']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my-files-sort')),
          matching: find.text(l10n.myFilesSortTitle),
        ),
        findsOneWidget,
      );
      expect(groupHeader(LocalFileGroupBy.album, 'Beta'), findsOneWidget);
    });

    testWidgets('a group that goes away and comes back starts collapsed', (
      tester,
    ) async {
      await open(
        tester,
        view: const MyFilesView(
          group: LocalFileGroupBy.album,
          expanded: {
            LocalFileGroupBy.album: {'Beta'},
          },
        ),
      );
      expect(shown(tester), ['b', 'a']);
      await library.delete('a');
      await library.delete('b');
      await tester.pumpAndSettle();
      expect(groupHeader(LocalFileGroupBy.album, 'Beta'), findsNothing);
      library.add(localFileOf('e', album: 'Beta', minute: 9));
      await tester.pumpAndSettle();
      expect(groupHeader(LocalFileGroupBy.album, 'Beta'), findsOneWidget);
      expect(shown(tester), isEmpty);
    });

    testWidgets('a group that appears later starts collapsed', (tester) async {
      await open(
        tester,
        view: const MyFilesView(group: LocalFileGroupBy.album),
      );
      library.add(localFileOf('e', album: 'Gamma', minute: 9));
      await tester.pumpAndSettle();
      expect(groupHeader(LocalFileGroupBy.album, 'Gamma'), findsOneWidget);
      expect(shown(tester), isEmpty);
    });
  });
}
